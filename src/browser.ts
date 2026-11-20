/** The long-lived WebKit browser and the session: one context, one page. */
import { Browser, BrowserContext, Page, webkit } from "playwright";
import { BOUND_MS } from "./contract";
import { Config } from "./config";
import * as log from "./log";
import { SAVED_PUNCH_PURGE } from "./recorder";

let browser: Browser | null = null;
let context: BrowserContext | null = null;
let page: Page | null = null;

async function liveBrowser(config: Config): Promise<Browser> {
  if (browser?.isConnected()) return browser;
  // Started on first use, and again after a crash: a dead browser would fail every later command.
  browser = await webkit.launch({ headless: config.headless, timeout: BOUND_MS.browserStart });
  context = null;
  page = null;
  return browser;
}

async function newContext(config: Config): Promise<BrowserContext> {
  const made = await (await liveBrowser(config)).newContext();
  await made.addInitScript(SAVED_PUNCH_PURGE.script, SAVED_PUNCH_PURGE.prefixes);
  return made;
}

async function newPage(made: BrowserContext): Promise<Page> {
  const opened = await made.newPage();
  opened.setDefaultTimeout(BOUND_MS.pageState);
  opened.setDefaultNavigationTimeout(BOUND_MS.pageLoad);
  // Every step on a crashed page fails: the next command gets another.
  opened.once("crash", () => {
    log.error("the page crashed");
    if (page === opened) page = null;
    abandonPage(opened);
  });
  return opened;
}

/** The session's page, made again when it was closed (after a failed command), it crashed, or the browser was
 * restarted. */
export async function sessionPage(config: Config): Promise<Page> {
  await liveBrowser(config);
  if (!context) context = await newContext(config);
  if (!page || page.isClosed()) page = await newPage(context);
  return page;
}

/** A new session for a sign-in: the old context and its saved sign-in gone. */
export async function freshSession(config: Config): Promise<Page> {
  await liveBrowser(config);
  if (context) await context.close();
  context = await newContext(config);
  page = await newPage(context);
  return page;
}

/** Closes a page no command may use again: after a failed command, or after it crashed. */
export async function abandonPage(abandoned: Page): Promise<void> {
  try {
    await abandoned.close();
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
