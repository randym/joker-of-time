import { Page } from "playwright";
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

/** What an HTTP answer means, for a page load or a gateway answer alike. */
export function checkStatus(status: number, what: string): void {
  if (status === 404) throw new Failure("not-found", `${what} answered 404`);
  if (status >= 500) throw new Failure("server-error", `${what} answered ${status}`);
}

/** Loads url in page. A timeout stays a timeout; any other failure to load, with the page still open, is no
 * connection (DNS, refused, TLS). */
export async function open(page: Page, url: URL): Promise<void> {
  let response;
  try {
    response = await page.goto(url.href, { waitUntil: "domcontentloaded", timeout: BOUND_MS.pageLoad });
  } catch (error) {
    if (page.isClosed() || (error instanceof Error && error.name === "TimeoutError")) throw error;
    throw new Failure("unreachable", `could not load ${url.origin}${url.pathname}`);
  }
  if (response) checkStatus(response.status(), `${url.origin}${url.pathname}`);
}

/** Checked at the moment a password is typed: a redirect could have landed the form somewhere else. */
export function checkSafeForPassword(page: Page): void {
  const url = new URL(page.url());
  if (!isHttpsOrLoopback(url)) throw new Failure("insecure-url", `refused to type a password into ${url.origin}`);
}
