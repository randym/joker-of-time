import { Page, Response } from "playwright";
import { BOUND_MS } from "./contract";
import { isHttpsOrLoopback } from "./config";

export type FailureKind =
  | "not-found"
  | "server-error"
  | "unreachable"
  | "signed-out"
  | "sign-in-refused"
  | "two-factor-asked"
  | "no-row-for-today"
  | "insecure-url";

/** A failure the site or a page showed; commands.ts turns its kind into an error code. */
export class Failure extends Error {
  constructor(readonly kind: FailureKind, message: string) {
    super(message);
  }
}

/** What an HTTP answer means, for a page load or a gateway answer alike: 404 and 410 (the address is wrong or gone)
 * not found, any other 4xx or 5xx the server failing. */
export function checkStatus(status: number, what: string): void {
  if (status < 400) return;
  if (status === 404 || status === 410) throw new Failure("not-found", `${what} answered ${status}`);
  throw new Failure("server-error", `${what} answered ${status}`);
}

/** The main frame's answer for a navigation, past any redirect: a 404 or 5xx behind a 3xx hop is the page's answer. */
export function isFinalNavigationAnswer(page: Page, response: Response): boolean {
  const redirect = response.status() >= 300 && response.status() < 400;
  return response.request().isNavigationRequest() && response.frame() === page.mainFrame() && !redirect;
}

/** Loads url in page and checks the page's own answer. A timeout stays a timeout. A failed load with an answer is
 * that answer (Chromium fails the navigation on an error answer with no body); without one, and the page still open,
 * it is no connection (DNS, refused, TLS). */
export async function open(page: Page, url: URL): Promise<void> {
  const where = `${url.origin}${url.pathname}`;
  const seen: { answer: Response | null } = { answer: null };
  const onResponse = (response: Response) => {
    if (isFinalNavigationAnswer(page, response)) seen.answer = response;
  };
  page.on("response", onResponse);
  try {
    seen.answer = (await page.goto(url.href, { waitUntil: "domcontentloaded", timeout: BOUND_MS.pageLoad })) ?? seen.answer;
  } catch (error) {
    if (page.isClosed() || (error instanceof Error && error.name === "TimeoutError")) throw error;
    if (!seen.answer) throw new Failure("unreachable", `could not load ${where}`);
    checkStatus(seen.answer.status(), where);
    throw error;
  } finally {
    page.off("response", onResponse);
  }
  if (seen.answer) checkStatus(seen.answer.status(), where);
}

/** Checked before each sign-in field is filled: a redirect could have landed the form somewhere else. */
export function checkSafeForCredentials(page: Page): void {
  const url = new URL(page.url());
  if (!isHttpsOrLoopback(url)) throw new Failure("insecure-url", `refused to sign in at ${url.origin}`);
}
