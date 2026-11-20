/**
 * Every state of King of Time's recorder page (My Recorder): signed in or out, the sign-in, the menu's timecard
 * link, the punch, and the script that empties its saved-punch queue. Each outcome is the gateway's own answer,
 * never what is still on screen.
 */
import { errors, Locator, Page, Request, Response, Route } from "playwright";
import { isHttpsOrLoopback } from "./config";
import { BOUND_MS } from "./contract";
import { checkSafeForCredentials, checkStatus, Failure, isFinalNavigationAnswer, open } from "./pages";
import { GATEWAY, RECORDER, SAVED_PUNCH_KEY_PREFIXES, SAVED_SIGN_IN_KEY } from "./selectors";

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

function isGatewayRequest(isRequest: (fields: URLSearchParams) => boolean): (request: Request) => boolean {
  return (request) =>
    request.method() === "POST" &&
    new URL(request.url()).pathname === GATEWAY.path &&
    isRequest(new URLSearchParams(request.postData() ?? ""));
}

/** The first matching request to finish (its body fully arrived) or fail, within timeout. Every listener goes when it
 * settles, by cancel too, so a wait that lost a race holds nothing on the page. */
function requestSettled(
  page: Page,
  matches: (request: Request) => boolean,
  timeout: number,
  cancel?: AbortSignal
): Promise<{ request: Request; failed: boolean }> {
  return new Promise((resolve, reject) => {
    const settle = () => {
      clearTimeout(timer);
      page.off("requestfinished", onFinished);
      page.off("requestfailed", onFailed);
      cancel?.removeEventListener("abort", onCancel);
    };
    const listener = (failed: boolean) => (request: Request) => {
      if (!matches(request)) return;
      settle();
      resolve({ request, failed });
    };
    const onFinished = listener(false);
    const onFailed = listener(true);
    const onCancel = () => {
      settle();
      reject(new Error("the wait was cancelled"));
    };
    const timer = setTimeout(() => {
      settle();
      reject(new errors.TimeoutError(`no answer from the recorder's gateway in ${timeout} ms`));
    }, timeout);
    page.on("requestfinished", onFinished);
    page.on("requestfailed", onFailed);
    cancel?.addEventListener("abort", onCancel);
  });
}

/** The gateway's response to the request isRequest knows, status checked. Start it before the action that sends the
 * request. */
async function gatewayResponse(
  page: Page,
  isRequest: (fields: URLSearchParams) => boolean,
  timeout: number = BOUND_MS.gatewayAnswer,
  cancel?: AbortSignal
): Promise<Response> {
  const { request, failed } = await requestSettled(page, isGatewayRequest(isRequest), timeout, cancel);
  if (failed) throw new Failure("unreachable", "the recorder's gateway could not be reached");
  const response = await request.response();
  if (!response) throw new Failure("server-error", "the recorder's gateway gave no response");
  checkStatus(response.status(), "the recorder's gateway");
  return response;
}

async function gatewayAnswer(
  page: Page,
  isRequest: (fields: URLSearchParams) => boolean,
  timeout?: number,
  cancel?: AbortSignal
): Promise<GatewayAnswer> {
  const response = await gatewayResponse(page, isRequest, timeout, cancel);
  try {
    return (await response.json()) as GatewayAnswer;
  } catch {
    throw new Failure("server-error", "the recorder's gateway answered with no JSON");
  }
}

/** Settles only when no sign-in is saved: the recorder decides from its saved sign-in alone, showing its account
 * window without one and checking it with the gateway with one (main.min.js:4381, 4490-4493). */
async function noSavedSignIn(page: Page, url: URL): Promise<"no saved sign-in"> {
  await open(page, url);
  if (await page.evaluate((key) => localStorage.getItem(key) === null, SAVED_SIGN_IN_KEY)) return "no saved sign-in";
  // The gateway's answer to the load check settles the race instead.
  return new Promise(() => {});
}

/** Loads the recorder and says whether it is signed in: from the gateway's answer to its check of a saved sign-in, or
 * no sign-in saved. A failed check still shows the name and the punch buttons (main.min.js:4927-4947), so the screen
 * alone can't say. */
export async function openRecorder(page: Page, url: URL): Promise<"signed-in" | "signed-out"> {
  const loser = new AbortController();
  const loadCheck = gatewayAnswer(page, GATEWAY.isLoadCheck, BOUND_MS.pageLoad + BOUND_MS.gatewayAnswer, loser.signal);
  let first;
  try {
    first = await Promise.race([loadCheck, noSavedSignIn(page, url)]);
  } finally {
    loser.abort();
  }
  if (first === "no saved sign-in") return "signed-out";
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

/** Types into the field only while the page still holds the document whose URL was checked: the field's handle is
 * that document's, so typing after the page moved on fails instead of landing on the new one. */
async function typeWhereSafe(page: Page, selector: string, value: string): Promise<void> {
  const field = await page.locator(selector).elementHandle({ timeout: BOUND_MS.pageState });
  if (!field) throw new Error(`no ${selector} on the recorder`);
  checkSafeForCredentials(page);
  await field.fill(value);
}

function isGatewayUrl(url: URL): boolean {
  return url.pathname === GATEWAY.path;
}

/** Clicks OK and waits for the gateway's answer to the sign-in. The password is in that request's body, and the
 * recorder posts it to its own gateway address, which may not be the page's: a gateway request to a URL neither https
 * nor loopback is aborted before it leaves. */
async function sendSignIn(page: Page): Promise<GatewayAnswer> {
  const refused: { url?: URL } = {};
  const guard = (route: Route) => {
    const url = new URL(route.request().url());
    if (isHttpsOrLoopback(url)) return route.fallback();
    refused.url = url;
    return route.abort();
  };
  await page.route(isGatewayUrl, guard);
  try {
    const [answer] = await Promise.all([gatewayAnswer(page, GATEWAY.isSignIn), page.locator(RECORDER.accountOk).click()]);
    return answer;
  } catch (error) {
    if (refused.url) throw new Failure("insecure-url", `refused to send the sign-in to ${refused.url.origin}`);
    throw error;
  } finally {
    // A page that crashed during the sign-in has no routes left to remove.
    if (!page.isClosed()) await page.unroute(isGatewayUrl, guard);
  }
}

export async function signIn(page: Page, login: string, password: string): Promise<void> {
  await typeWhereSafe(page, RECORDER.accountId, login);
  await typeWhereSafe(page, RECORDER.accountPassword, password);
  const answer = await sendSignIn(page);
  if (answer.result !== "OK") throw signInFailure(answer.code ?? "");
  // The sign-in lasts only once the recorder has saved it and shows the name: a command before that finds it signed out.
  await page.waitForFunction(
    ([key, name]) => localStorage.getItem(key) !== null && Boolean(document.querySelector(name)?.textContent?.trim()),
    [SAVED_SIGN_IN_KEY, RECORDER.employeeName],
    { timeout: BOUND_MS.pageState }
  );
}

/** Opens the timecard as a person would: the menu, its timecard item, and the recorder's own move to the URL its
 * gateway answers with. Only an OK answer moves the recorder, and the move discards the answer's body before it can be
 * read, so the move is the outcome: a recorder that stays runs out the bound. */
export async function openTimecardFromMenu(page: Page): Promise<void> {
  await page.locator(RECORDER.menuIcon).click();
  const [, navigation] = await Promise.all([
    gatewayResponse(page, GATEWAY.isTimecardLink),
    page.waitForResponse((response) => isFinalNavigationAnswer(page, response), {
      timeout: BOUND_MS.gatewayAnswer + BOUND_MS.pageLoad,
    }),
    page.locator(RECORDER.timecardMenuItem).click(),
  ]);
  checkStatus(navigation.status(), "the timecard");
  await page.waitForLoadState("domcontentloaded", { timeout: BOUND_MS.pageLoad });
}

/** The punch button, once a click would reach it (visible, stable, enabled, not covered): a trial click, so nothing is
 * sent yet. */
export async function punchButton(page: Page, kind: PunchKind): Promise<Locator> {
  const button = page.locator(kind === "clock-in" ? RECORDER.clockIn : RECORDER.clockOut);
  await button.click({ trial: true, timeout: BOUND_MS.pageState });
  return button;
}

/** Clicks the punch button and waits for the gateway's answer to the punch. */
export async function press(page: Page, button: Locator): Promise<void> {
  const [answer] = await Promise.all([gatewayAnswer(page, GATEWAY.isPunch), button.click()]);
  if (answer.result !== "OK") throw new Failure("server-error", `the punch answered NG ${answer.code ?? ""}`);
}
