const isDev = process.env.JOT_DEV === "1";

// Log to stderr: stdout is the protocol's alone (src/contract.ts).
// In production, only errors go to stderr so user logs don't fill up; info/debug are dev-only.
export function info(...args: unknown[]): void {
  if (isDev) console.error(...args);
}

export function error(...args: unknown[]): void {
  console.error(...args);
}

export function debug(...args: unknown[]): void {
  if (process.env.DEBUG) {
    if (isDev) console.error(...args);
  }
}
