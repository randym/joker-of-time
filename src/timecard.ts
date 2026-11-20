/** The timecard page's states (its table, or its session-expired dialog) and the rows a command reads. */
import { Page } from "playwright";
import { BOUND_MS, Timecard } from "./contract";
import { Failure } from "./pages";
import { TIMECARD } from "./selectors";

export interface Row {
  date: string;
  workDayType: string;
  start: string;
  end: string;
}

export interface Punches {
  /** HH:mm, or null. */
  clockedInAt: string | null;
  clockedOutAt: string | null;
}

/** Today's row, and yesterday's punches when the page shows its row: a shift past midnight is open on yesterday's. */
export interface TimecardRead {
  today: Timecard;
  yesterday: Punches | null;
}

const TIME = /\d{1,2}:\d{2}/;

function pad(number: number): string {
  return String(number).padStart(2, "0");
}

function timeIn(cell: string): string | null {
  const match = cell.match(TIME);
  return match ? match[0].padStart(5, "0") : null;
}

function monthDay(date: Date): string {
  return `${pad(date.getMonth() + 1)}/${pad(date.getDate())}`;
}

/** The row whose date cell holds the date's MM/DD. */
function rowFor(rows: Row[], date: Date): Row | undefined {
  return rows.find((candidate) => candidate.date.includes(monthDay(date)));
}

function punchesIn(row: Row): Punches {
  return { clockedInAt: timeIn(row.start), clockedOutAt: timeIn(row.end) };
}

/** Today's row as a timecard, or null when there is none; a working day is 平日 or blank (blank: a working day not
 * yet punched). */
export function todayFrom(rows: Row[], today: Date, syncedAt: Date = new Date()): Timecard | null {
  const row = rowFor(rows, today);
  if (!row) return null;
  return {
    date: `${today.getFullYear()}-${monthDay(today).replace("/", "-")}`,
    isWorkingDay: row.workDayType === "平日" || row.workDayType === "",
    ...punchesIn(row),
    syncedAt: syncedAt.toISOString(),
  };
}

async function readRows(page: Page): Promise<Row[]> {
  const table = page.locator(TIMECARD.table).first();
  const sessionExpired = page.locator(TIMECARD.sessionExpired).first();
  // Either may come first; the dialog wins when it is drawn over the table.
  await table.or(sessionExpired).first().waitFor({ state: "visible", timeout: BOUND_MS.pageState });
  if (await sessionExpired.isVisible()) throw new Failure("signed-out", "the timecard shows its session-expired dialog");
  return table.locator(TIMECARD.rows).evaluateAll(
    (elements, cells) =>
      elements.map((row) => {
        const text = (selector: string) => row.querySelector(selector)?.textContent?.trim() ?? "";
        return { date: text(cells.date), workDayType: text(cells.workDayType), start: text(cells.start), end: text(cells.end) };
      }),
    { date: TIMECARD.date, workDayType: TIMECARD.workDayType, start: TIMECARD.start, end: TIMECARD.end }
  );
}

/** Today's row must be on the page; yesterday's is not when today begins the page's period. */
export async function readTimecard(page: Page, today: Date, yesterday: Date): Promise<TimecardRead> {
  const rows = await readRows(page);
  const timecard = todayFrom(rows, today);
  if (!timecard) throw new Failure("no-row-for-today", "the timecard has no row for today");
  const yesterdayRow = rowFor(rows, yesterday);
  return { today: timecard, yesterday: yesterdayRow ? punchesIn(yesterdayRow) : null };
}
