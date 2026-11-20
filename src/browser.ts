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
  return opened;
}

/** The session's page, made again when it was closed (after an unconfirmed punch) or the browser was restarted. */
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

/** Closes the page after an unconfirmed punch: stops its request in flight and the recorder's own save of it. */
export async function abandonPage(abandoned: Page): Promise<void> {
  try {
    await abandoned.close();
  } catch (error) {
    log.error("could not close the page after an unconfirmed punch:", error);
  }
}

export async function closeBrowser(): Promise<void> {
  if (browser) await browser.close();
}
