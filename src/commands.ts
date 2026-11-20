/**
 * The pipeline: each command's steps in order, over one closed state, and the one place a failure becomes an error
 * code (by its type, never by its message).
 */
import { Page } from "playwright";
import { closePage, discardSession, freshSession, sessionPage } from "./browser";
import { Config } from "./config";
import { AuthenticateRequest, CommandName, ErrorCode, Request, Response, Timecard } from "./contract";
import * as log from "./log";
import { Failure, FailureKind } from "./pages";
import * as recorder from "./recorder";
import { Punches, readTimecard as readRows, TimecardRead } from "./timecard";

interface CommandState {
  request: Request;
  page: Page;
  /** Taken once as the command starts: one that runs past midnight still reads the rows it began with. */
  today: Date;
  yesterday: Date;
  /** The latest timecard read; moved to beforeTheClick at the click, so after it only a read after the click is
   * answered. */
  timecard: TimecardRead | null;
  beforeTheClick: TimecardRead | null;
  clicked: boolean;
}

type Step = (state: CommandState, config: Config) => Promise<void>;

type RefusalCode = "already_clocked_in" | "not_clocked_in" | "already_clocked_out";

class Refusal extends Error {
  constructor(readonly code: RefusalCode) {
    super(code);
  }
}

function timecardRead(state: CommandState): TimecardRead {
  if (!state.timecard) throw new Error("no timecard read before this step");
  return state.timecard;
}

const openRecorder: Step = async (state, config) => {
  await recorder.openRecorder(state.page, config.recorderUrl);
};

const openSignedInRecorder: Step = async (state, config) => {
  if ((await recorder.openRecorder(state.page, config.recorderUrl)) === "signed-out") {
    throw new Failure("signed-out", "the recorder is signed out");
  }
};

const signIn: Step = async (state) => {
  const { login, password } = state.request as AuthenticateRequest;
  await recorder.signIn(state.page, login, password);
};

const openTimecard: Step = async (state) => {
  await recorder.openTimecardFromMenu(state.page);
};

const readTimecard: Step = async (state) => {
  state.timecard = await readRows(state.page, state.today, state.yesterday);
};

const refuseIfClockedIn: Step = async (state) => {
  if (timecardRead(state).today.clockedInAt) throw new Refusal("already_clocked_in");
};

/** A clock-out closes today's shift or, when today has no clock-in, one open since yesterday (past midnight). */
const refuseUnlessShiftOpen: Step = async (state) => {
  const { today, yesterday } = timecardRead(state);
  if (today.clockedOutAt) throw new Refusal("already_clocked_out");
  const openSinceYesterday = Boolean(yesterday?.clockedInAt && !yesterday.clockedOutAt);
  if (!today.clockedInAt && !openSinceYesterday) throw new Refusal("not_clocked_in");
};

function punch(kind: recorder.PunchKind): Step {
  return async (state) => {
    const button = await recorder.punchButton(state.page, kind);
    // The commit point: from here a failure can't promise the punch didn't land.
    state.beforeTheClick = timecardRead(state);
    state.timecard = null;
    state.clicked = true;
    await recorder.press(state.page, button);
  };
}

function appeared(field: keyof Punches, before: Punches | null, after: Punches | null): boolean {
  return Boolean(after?.[field]) && !before?.[field];
}

/** The punch shows where it didn't before the click: a clock-in on today's row; a clock-out on today's, or on
 * yesterday's, where the recorder may land the end of a shift past midnight. */
function confirmPunch(kind: recorder.PunchKind): Step {
  return async (state) => {
    const before = state.beforeTheClick;
    const after = timecardRead(state);
    if (!before) throw new Error("no timecard read before the click");
    const shown =
      kind === "clock-in"
        ? appeared("clockedInAt", before.today, after.today)
        : appeared("clockedOutAt", before.today, after.today) ||
          appeared("clockedOutAt", before.yesterday, after.yesterday);
    if (!shown) throw new Error(`the timecard doesn't show the ${kind}`);
  };
}

const STEPS: Record<CommandName, Step[]> = {
  authenticate: [openRecorder, signIn],
  sync: [openSignedInRecorder, openTimecard, readTimecard],
  "clock-in": [
    openSignedInRecorder, openTimecard, readTimecard, refuseIfClockedIn,
    openSignedInRecorder, punch("clock-in"), openTimecard, readTimecard, confirmPunch("clock-in"),
  ],
  "clock-out": [
    openSignedInRecorder, openTimecard, readTimecard, refuseUnlessShiftOpen,
    openSignedInRecorder, punch("clock-out"), openTimecard, readTimecard, confirmPunch("clock-out"),
  ],
};

const CODE_FOR_FAILURE: Record<FailureKind, ErrorCode> = {
  "not-found": "not_found",
  "server-error": "server_error",
  unreachable: "site_unreachable",
  "signed-out": "authentication_required",
  "sign-in-refused": "invalid_credentials",
  "two-factor-asked": "unknown",
  "no-row-for-today": "unreadable_timecard",
  "insecure-url": "unknown",
};

function codeFor(error: unknown, clicked: boolean): ErrorCode {
  if (clicked) return "punch_unconfirmed";
  if (error instanceof Refusal) return error.code;
  if (error instanceof Failure) return CODE_FOR_FAILURE[error.kind];
  if (error instanceof Error && error.name === "TimeoutError") return "timeout";
  return "unknown";
}

function withTimecard(state: CommandState | null): { timecard?: Timecard } {
  return state?.timecard ? { timecard: state.timecard.today } : {};
}

function commandDays(now: Date): { today: Date; yesterday: Date } {
  return { today: now, yesterday: new Date(now.getFullYear(), now.getMonth(), now.getDate() - 1) };
}

/** Runs one request to its response; never throws. */
export async function run(request: Request, config: Config): Promise<Response> {
  const days = commandDays(new Date());
  let state: CommandState | null = null;
  try {
    const page = request.name === "authenticate" ? await freshSession(config) : await sessionPage(config);
    state = { request, page, ...days, timecard: null, beforeTheClick: null, clicked: false };
    for (const step of STEPS[request.name]) await step(state, config);
    return { id: request.id, ok: true, ...withTimecard(state) };
  } catch (error) {
    const code = codeFor(error, state?.clicked ?? false);
    log.error(`${request.name} ${request.id}: ${code}:`, error instanceof Error ? error.message : error);
    // A sign-in that failed after the gateway's OK may have left the recorder's saved sign-in in the context.
    if (request.name === "authenticate") await discardSession();
    return { id: request.id, ok: false, error: code, ...withTimecard(state) };
  } finally {
    // Nothing of this command's reaches the next one: a navigation still to come (Chromium's own error page after a
    // failed load), or a punch in flight, which the recorder would save and resend. The context stays, and the saved
    // sign-in with it.
    if (state) await closePage(state.page);
  }
}
