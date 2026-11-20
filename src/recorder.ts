/**
 * Every state of King of Time's recorder page (My Recorder): signed in or out, the sign-in, the menu's timecard
 * link, the punch, and the script that empties its saved-punch queue. Each outcome is the gateway's own answer,
 * never what is still on screen.
 */
import { Locator, Page, Request, Response } from "playwright";
import { BOUND_MS } from "./contract";
import { checkSafeForPassword, checkStatus, Failure, open } from "./pages";
import { GATEWAY, RECORDER, SAVED_PUNCH_KEY_PREFIXES } from "./selectors";

interface GatewayAnswer {
  result?: string;
  code?: string;
}

export type PunchKind = "clock-in" | "clock-out";

/**
 * Installed on every context (browser.ts) and run before the recorder's own script on every load: the recorder
 * resends the punches it saved (unanswered, offline, or answered 998) on its next load, and a punch the helper has
 * already answered for must never land later.
 */
export function emptySavedPunches(prefixes: string[]): void {
  if (location.protocol !== "http:" && location.protocol !== "https:") return;
  for (const key of Object.keys(localStorage)) {
    if (prefixes.some((prefix) => key.startsWith(prefix))) localStorage.removeItem(key);
  }
}

export const SAVED_PUNCH_PURGE = { script: emptySavedPunches, prefixes: SAVED_PUNCH_KEY_PREFIXES };

/** The gateway's response to the request isRequest knows. Start it before the action that sends the request. */
async function gatewayResponse(
  page: Page,
  isRequest: (fields: URLSearchParams) => boolean,
  timeout: number = BOUND_MS.gatewayAnswer
): Promise<Response> {
  const matches = (request: Request) =>
    request.method() === "POST" &&
    new URL(request.url()).pathname === GATEWAY.path &&
    isRequest(new URLSearchParams(request.postData() ?? ""));
  const failed = page
    .waitForEvent("requestfailed", { predicate: matches, timeout })
    .then((): never => {
      throw new Failure("unreachable", "the recorder's gateway could not be reached");
    });
  const response = await Promise.race([
    page.waitForResponse((answer) => matches(answer.request()), { timeout }),
    failed,
  ]);
  checkStatus(response.status(), "the recorder's gateway");
  return response;
}

async function gatewayAnswer(
  page: Page,
  isRequest: (fields: URLSearchParams) => boolean,
  timeout: number = BOUND_MS.gatewayAnswer
): Promise<GatewayAnswer> {
  const response = await gatewayResponse(page, isRequest, timeout);
  try {
    return (await response.json()) as GatewayAnswer;
  } catch {
    throw new Failure("server-error", "the recorder's gateway answered with no JSON");
  }
}

/** Loads the recorder and says whether it is signed in: from the gateway's answer to its check of a saved sign-in,
 * or its account window when no sign-in is saved. A failed check still shows the name and the punch buttons
 * (main.min.js:4927-4947), so the screen alone can't say. */
export async function openRecorder(page: Page, url: URL): Promise<"signed-in" | "signed-out"> {
  const loadCheck = gatewayAnswer(page, GATEWAY.isLoadCheck, BOUND_MS.pageLoad + BOUND_MS.gatewayAnswer);
  const accountWindow = open(page, url).then(() =>
    page.locator(RECORDER.accountWindow).waitFor({ state: "visible", timeout: BOUND_MS.gatewayAnswer })
  );
  const first = await Promise.race([loadCheck, accountWindow.then(() => "account window" as const)]);
  if (first === "account window") return "signed-out";
  if (first.result === "OK") return "signed-in";
  if (first.code === GATEWAY.siteFailureCode || !first.result) {
    throw new Failure("server-error", `the recorder's sign-in check answered ${first.result ?? "nothing"} ${first.code ?? ""}`);
  }
  return "signed-out";
}

function signInFailure(code: string): Failure {
  if (GATEWAY.signInTwoFactorCodes.includes(code)) return new Failure("two-factor-asked", "sign-in asked for a two-factor code");
  if (GATEWAY.signInRefusedCodes.includes(code)) return new Failure("sign-in-refused", `sign-in refused (${code})`);
  return new Failure("server-error", `sign-in answered NG ${code || "with no code"}`);
}

export async function signIn(page: Page, login: string, password: string): Promise<void> {
  await page.locator(RECORDER.accountId).fill(login);
  checkSafeForPassword(page);
  await page.locator(RECORDER.accountPassword).fill(password);
  const [answer] = await Promise.all([gatewayAnswer(page, GATEWAY.isSignIn), page.locator(RECORDER.accountOk).click()]);
  if (answer.result !== "OK") throw signInFailure(answer.code ?? "");
}

/** Opens the timecard as a person would: the menu, its timecard item, and the recorder's own move to the URL its
 * gateway answers with. Only an OK answer moves the recorder, and the move discards the answer's body before it can be
 * read, so the move is the outcome: a recorder that stays runs out the bound. */
export async function openTimecardFromMenu(page: Page): Promise<void> {
  await page.locator(RECORDER.menuIcon).click();
  const [, navigation] = await Promise.all([
    gatewayResponse(page, GATEWAY.isTimecardLink),
    page.waitForResponse((response) => response.request().isNavigationRequest() && response.frame() === page.mainFrame(), {
      timeout: BOUND_MS.gatewayAnswer + BOUND_MS.pageLoad,
    }),
    page.locator(RECORDER.timecardMenuItem).click(),
  ]);
  checkStatus(navigation.status(), "the timecard");
  await page.waitForLoadState("domcontentloaded", { timeout: BOUND_MS.pageLoad });
}

/** The punch button, once it can be clicked. Nothing is sent yet. */
export async function punchButton(page: Page, kind: PunchKind): Promise<Locator> {
  const button = page.locator(kind === "clock-in" ? RECORDER.clockIn : RECORDER.clockOut);
  await button.waitFor({ state: "visible", timeout: BOUND_MS.pageState });
  return button;
}

/** Clicks the punch button and waits for the gateway's answer to the punch. */
export async function press(page: Page, button: Locator): Promise<void> {
  const [answer] = await Promise.all([gatewayAnswer(page, GATEWAY.isPunch), button.click()]);
  if (answer.result !== "OK") throw new Failure("server-error", `the punch answered NG ${answer.code ?? ""}`);
}
