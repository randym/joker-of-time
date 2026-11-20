/**
 * The pipeline: each command's steps in order, over one closed state, and the one place a failure becomes an error
 * code (by its type, never by its message).
 */
import { Page } from "playwright";
import { abandonPage, freshSession, sessionPage } from "./browser";
import { Config } from "./config";
import { AuthenticateRequest, CommandName, ErrorCode, Request, Response, Timecard } from "./contract";
import * as log from "./log";
import { Failure, FailureKind } from "./pages";
import * as recorder from "./recorder";
import { readToday } from "./timecard";

interface CommandState {
  request: Request;
  page: Page;
  /** The latest timecard read; cleared at the click, so after it only a timecard read after the click is answered. */
  timecard: Timecard | null;
  clicked: boolean;
}

type Step = (state: CommandState, config: Config) => Promise<void>;

type RefusalCode = "already_clocked_in" | "not_clocked_in" | "already_clocked_out";

class Refusal extends Error {
  constructor(readonly code: RefusalCode) {
    super(code);
  }
}

function timecardRead(state: CommandState): Timecard {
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
  state.timecard = await readToday(state.page, new Date());
};

const refuseIfClockedIn: Step = async (state) => {
  if (timecardRead(state).clockedInAt) throw new Refusal("already_clocked_in");
};

const refuseUnlessClockedIn: Step = async (state) => {
  const { clockedInAt, clockedOutAt } = timecardRead(state);
  if (!clockedInAt) throw new Refusal("not_clocked_in");
  if (clockedOutAt) throw new Refusal("already_clocked_out");
};

function punch(kind: recorder.PunchKind): Step {
  return async (state) => {
    const button = await recorder.punchButton(state.page, kind);
    // The commit point: from here a failure can't promise the punch didn't land.
    state.timecard = null;
    state.clicked = true;
    await recorder.press(state.page, button);
  };
}

function confirmPunch(kind: recorder.PunchKind): Step {
  return async (state) => {
    const { clockedInAt, clockedOutAt } = timecardRead(state);
    if (!(kind === "clock-in" ? clockedInAt : clockedOutAt)) throw new Error(`the timecard doesn't show the ${kind}`);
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
    openSignedInRecorder, openTimecard, readTimecard, refuseUnlessClockedIn,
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
  return state?.timecard ? { timecard: state.timecard } : {};
}

/** Runs one request to its response; never throws. */
export async function run(request: Request, config: Config): Promise<Response> {
  let state: CommandState | null = null;
  try {
    const page = request.name === "authenticate" ? await freshSession(config) : await sessionPage(config);
    state = { request, page, timecard: null, clicked: false };
    for (const step of STEPS[request.name]) await step(state, config);
    return { id: request.id, ok: true, ...withTimecard(state) };
  } catch (error) {
    const code = codeFor(error, state?.clicked ?? false);
    log.error(`${request.name} ${request.id}: ${code}:`, error instanceof Error ? error.message : error);
    if (state && code === "punch_unconfirmed") await abandonPage(state.page);
    return { id: request.id, ok: false, error: code, ...withTimecard(state) };
  }
}
