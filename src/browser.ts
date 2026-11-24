/** The long-lived WebKit browser and the session: one context, and a new page for each command. */
import { Browser, BrowserContext, Page, webkit } from "playwright";
import { BOUND_MS } from "./contract";
import { Config } from "./config";
import * as log from "./log";
import { SAVED_PUNCH_PURGE } from "./recorder";

let browser: Browser | null = null;
let context: BrowserContext | null = null;

async function liveBrowser(config: Config): Promise<Browser> {
  if (browser?.isConnected()) return browser;
  // Started on first use, and again after a crash: a dead browser would fail every later command.
  browser = await webkit.launch({ headless: config.headless, timeout: BOUND_MS.browserStart });
  context = null;
  return browser;
}

async function newContext(config: Config): Promise<BrowserContext> {
  // English, whatever the Mac's language: the site draws a signed-out page, its session-expired dialog among them, in
  // the language the browser asks for, and the helper knows that dialog by its English text (src/selectors.ts).
  // Signed-in pages keep the account's language.
  const made = await (await liveBrowser(config)).newContext({ locale: "en-US" });
  await made.addInitScript(SAVED_PUNCH_PURGE.script, SAVED_PUNCH_PURGE.prefixes);
  return made;
}

async function newPage(made: BrowserContext): Promise<Page> {
  const opened = await made.newPage();
  opened.setDefaultTimeout(BOUND_MS.pageState);
  opened.setDefaultNavigationTimeout(BOUND_MS.pageLoad);
  return opened;
}

/** A command's page, in the session's context. Each command closes its page when it ends (commands.ts), so a load
 * never starts on a page that a navigation of another command's, or a timer of a page left open, can interrupt. */
export async function sessionPage(config: Config): Promise<Page> {
  await liveBrowser(config);
  if (!context) context = await newContext(config);
  return newPage(context);
}

/** A new session for a sign-in: the old context and its saved sign-in gone. */
export async function freshSession(config: Config): Promise<Page> {
  await liveBrowser(config);
  if (context) await context.close();
  context = await newContext(config);
  return newPage(context);
}

/** Ends the session: the context closed with its saved sign-in, so the next command starts a new, empty one. */
export async function discardSession(): Promise<void> {
  const discarded = context;
  context = null;
  try {
    await discarded?.close();
  } catch (error) {
    log.error("could not close the session:", error);
  }
}

export async function closePage(closing: Page): Promise<void> {
  try {
    await closing.close();
  } catch (error) {
    log.error("could not close the page:", error);
  }
}

/** Waits at most its bound: the process exits after it either way, and Playwright kills a browser it launched then. */
export async function closeBrowser(): Promise<void> {
  if (!browser) return;
  let timer: NodeJS.Timeout | undefined;
  const ranOut = new Promise<void>((resolve) => {
    timer = setTimeout(() => {
      log.error(`the browser did not close in ${BOUND_MS.browserClose} ms`);
      resolve();
    }, BOUND_MS.browserClose);
  });
  try {
    await Promise.race([browser.close(), ranOut]);
  } finally {
    clearTimeout(timer);
  }
}
