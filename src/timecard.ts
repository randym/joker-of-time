/** The timecard page's states (its table, or its session-expired dialog) and today's row. */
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

const TIME = /\d{1,2}:\d{2}/;

function pad(number: number): string {
  return String(number).padStart(2, "0");
}

function timeIn(cell: string): string | null {
  const match = cell.match(TIME);
  return match ? match[0].padStart(5, "0") : null;
}

/** Today's row as a timecard, or null when there is none: the row whose date cell holds today's MM/DD; a working
 * day is 平日 or blank (blank: a working day not yet punched). */
export function todayFrom(rows: Row[], today: Date, syncedAt: Date = new Date()): Timecard | null {
  const monthDay = `${pad(today.getMonth() + 1)}/${pad(today.getDate())}`;
  const row = rows.find((candidate) => candidate.date.includes(monthDay));
  if (!row) return null;
  return {
    date: `${today.getFullYear()}-${monthDay.replace("/", "-")}`,
    isWorkingDay: row.workDayType === "平日" || row.workDayType === "",
    clockedInAt: timeIn(row.start),
    clockedOutAt: timeIn(row.end),
    syncedAt: syncedAt.toISOString(),
  };
}

export async function readToday(page: Page, today: Date): Promise<Timecard> {
  const table = page.locator(TIMECARD.table).first();
  const sessionExpired = page.locator(TIMECARD.sessionExpired).first();
  await table.or(sessionExpired).waitFor({ state: "visible", timeout: BOUND_MS.pageState });
  if (await sessionExpired.isVisible()) throw new Failure("signed-out", "the timecard shows its session-expired dialog");
  const rows = await table.locator(TIMECARD.rows).evaluateAll(
    (elements, cells) =>
      elements.map((row) => {
        const text = (selector: string) => row.querySelector(selector)?.textContent?.trim() ?? "";
        return { date: text(cells.date), workDayType: text(cells.workDayType), start: text(cells.start), end: text(cells.end) };
      }),
    { date: TIMECARD.date, workDayType: TIMECARD.workDayType, start: TIMECARD.start, end: TIMECARD.end }
  );
  const timecard = todayFrom(rows, today);
  if (!timecard) throw new Failure("no-row-for-today", "the timecard has no row for today");
  return timecard;
}
