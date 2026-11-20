/**
 * The helper's contract with the Swift app. Swift codes against this file.
 *
 * Process: one long-lived `node cli.js`, no arguments. One JSON request per line on stdin, one JSON response per line
 * on stdout, and nothing else on stdout. Login and password cross only in an authenticate request: never in argv or
 * env, and they are never logged.
 *
 * Order: requests run one at a time, in arrival order, and are answered in that order; each response carries its
 * request's id. A blank line is ignored. A line that is not JSON, or has no string id, is not answered (it is logged).
 * A line with an id that is not a valid request is answered `invalid_request`, in its turn.
 *
 * Stdin closed: the command in flight finishes and is answered, the queued ones are dropped (their ids logged), the
 * browser is closed, and the process exits 0. Stdout gone: the same, unanswered.
 *
 * Time: every step waits at most its bound (BOUND_MS), inside the flow, and nothing runs after a step that ran out.
 * Each command's longest run is the sum of its steps' bounds: authenticate 2.5 min, sync 3.5 min, clock-in and
 * clock-out 6.5 min. The helper answers every command within its longest run. A caller's deadline is a hang guard
 * only, and its one action is to end the process; after that the state is unknown and the next start syncs.
 *
 * Punches: the click is the commit point. Before it, a failure means nothing was punched. After it, success needs
 * the gateway's OK and the timecard read again showing the punch; anything else is `punch_unconfirmed`, and the
 * caller syncs before anything else and never repeats the punch blind: the punch may have landed.
 *
 * Sign-in answers (`account_verify`), read as the recorder's own script reads them (mock-site/reference/js/
 * main.min.js:242-286, 4578-4615; its message for each code at :153-204): OK signs in. NG 112 or 113 (a two-factor
 * code asked; the helper can't give one): `unknown`. NG with a code the script names as refusing the account (002 to
 * 012, 101, 102, 110: unusable, locked, IP not allowed, ID or password wrong, before hiring, after leaving):
 * `invalid_credentials`. Any other NG (blank, 000, 001, 998, 999, 109, 111, or a code the script doesn't list, all
 * the site failing): `server_error`. The recorder's check of a saved sign-in on load: NG 998 or no body
 * `server_error`, any other NG `authentication_required`. Unverified: which code the server sends for which case, a
 * wrong password in particular; the script says only what it shows for each.
 */

export type CommandName = "authenticate" | "sync" | "clock-in" | "clock-out";

export interface AuthenticateRequest {
  id: string;
  name: "authenticate";
  login: string;
  password: string;
}

export type Request = AuthenticateRequest | { id: string; name: "sync" | "clock-in" | "clock-out" };

export type ErrorCode =
  /** The recorder is signed out (its account window, or its saved sign-in refused on load), or the timecard shows
   * its session-expired dialog. */
  | "authentication_required"
  /** The recorder's gateway refused the account at sign-in. */
  | "invalid_credentials"
  /** Refused before any click. */
  | "already_clocked_in"
  | "not_clocked_in"
  | "already_clocked_out"
  /** Clicked, but no gateway OK, or the timecard read again failed or doesn't show the punch. */
  | "punch_unconfirmed"
  /** The timecard has no row for today. */
  | "unreadable_timecard"
  /** A page answered 404. */
  | "not_found"
  /** A page or the gateway answered 5xx, or the gateway answered that the site is failing. */
  | "server_error"
  /** No connection: DNS, refused, TLS. */
  | "site_unreachable"
  /** A step ran out before any punch was sent. */
  | "timeout"
  | "invalid_request"
  /** Anything else, a two-factor request included. */
  | "unknown";

export interface Timecard {
  /** Today, YYYY-MM-DD. */
  date: string;
  /** Today's 勤務日種別 is 平日 or blank. */
  isWorkingDay: boolean;
  /** HH:mm, or null. */
  clockedInAt: string | null;
  /** HH:mm, or null. */
  clockedOutAt: string | null;
  /** When the timecard was read, ISO 8601. */
  syncedAt: string;
}

/** A response carries the timecard when its command read one; after a click, only one read after the click. */
export type Response =
  | { id: string; ok: true; timecard?: Timecard }
  | { id: string; ok: false; error: ErrorCode; timecard?: Timecard };

export const BOUND_MS = {
  browserStart: 30_000,
  pageLoad: 30_000,
  pageState: 15_000,
  /** Under the recorder's own 60 s request timeout, so its save of an unanswered punch never fires while our page is
   * open. */
  gatewayAnswer: 30_000,
} as const;

export type ReadLine =
  | { kind: "blank" }
  | { kind: "unanswerable"; reason: string }
  | { kind: "invalid"; id: string }
  | { kind: "request"; request: Request };

function isNonEmptyString(value: unknown): value is string {
  return typeof value === "string" && value !== "";
}

export function readRequest(line: string): ReadLine {
  if (line.trim() === "") return { kind: "blank" };
  let parsed: unknown;
  try {
    parsed = JSON.parse(line);
  } catch {
    return { kind: "unanswerable", reason: "not JSON" };
  }
  if (typeof parsed !== "object" || parsed === null) return { kind: "unanswerable", reason: "not an object" };
  const fields = parsed as Record<string, unknown>;
  if (!isNonEmptyString(fields.id)) return { kind: "unanswerable", reason: "no string id" };
  const id = fields.id;
  if (fields.name === "authenticate") {
    if (!isNonEmptyString(fields.login) || !isNonEmptyString(fields.password)) return { kind: "invalid", id };
    return { kind: "request", request: { id, name: "authenticate", login: fields.login, password: fields.password } };
  }
  if (fields.name === "sync" || fields.name === "clock-in" || fields.name === "clock-out") {
    return { kind: "request", request: { id, name: fields.name } };
  }
  return { kind: "invalid", id };
}
