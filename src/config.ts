export interface Config {
  recorderUrl: URL;
  headless: boolean;
}

const LOOPBACK_HOSTS = ["127.0.0.1", "localhost", "[::1]"];

/** Credentials go only to https, or to loopback for the local mock (the repo's security rule). */
export function isHttpsOrLoopback(url: URL): boolean {
  return url.protocol === "https:" || (url.protocol === "http:" && LOOPBACK_HOSTS.includes(url.hostname));
}

export class ConfigError extends Error {}

/** Read once at start. The build bakes KOT_RECORDER_URL and KOT_HEADLESS in (scripts/inject-env.js); dev sets them in env. */
export function readConfig(): Config {
  const recorderUrl = process.env.KOT_RECORDER_URL;
  if (!recorderUrl) throw new ConfigError("KOT_RECORDER_URL is not set");
  let url: URL;
  try {
    url = new URL(recorderUrl);
  } catch {
    throw new ConfigError(`KOT_RECORDER_URL is not a URL: ${recorderUrl}`);
  }
  if (!isHttpsOrLoopback(url)) {
    throw new ConfigError(`KOT_RECORDER_URL must be https (or loopback, for the mock): ${recorderUrl}`);
  }
  return { recorderUrl: url, headless: process.env.KOT_HEADLESS !== "false" };
}
