/** The daemon: reads request lines from stdin, runs one at a time in arrival order, and is the one writer of stdout. */
import * as readline from "readline";
import { closeBrowser } from "./browser";
import { run } from "./commands";
import { Config } from "./config";
import { readRequest, Response } from "./contract";
import * as log from "./log";

interface Queued {
  id: string;
  respond: () => Promise<Response>;
}

const queue: Queued[] = [];
let lines: readline.Interface | null = null;
let running = false;
let stopping = false;
let stdoutGone = false;

// Resolves once the line is handed to the OS: on macOS a pipe write is asynchronous, and exiting first loses it.
function write(response: Response): Promise<void> {
  if (stdoutGone) return Promise.resolve();
  return new Promise((resolve) => process.stdout.write(JSON.stringify(response) + "\n", () => resolve()));
}

async function shutDown(): Promise<void> {
  try {
    await closeBrowser();
  } catch (error) {
    log.error("could not close the browser:", error);
  }
  process.exit(0);
}

async function respond(queued: Queued): Promise<Response> {
  try {
    return await queued.respond();
  } catch (error) {
    // A fault of ours, not the site's: the request is still answered, so the answers stay in step.
    log.error(`${queued.id}: unknown:`, error);
    return { id: queued.id, ok: false, error: "unknown" };
  }
}

async function drain(): Promise<void> {
  running = true;
  while (queue.length > 0) {
    await write(await respond(queue.shift() as Queued));
  }
  running = false;
  if (stopping) await shutDown();
}

function startDraining(): void {
  drain().catch((error) => {
    log.error("the queue stopped:", error);
  });
}

function stop(reason: string): void {
  stopping = true;
  const dropped = queue.splice(0).map((queued) => queued.id);
  log.info(`${reason}; dropped:`, dropped.length > 0 ? dropped.join(", ") : "none");
  lines?.close();
  if (!running) {
    shutDown().catch((error) => {
      log.error("could not shut down:", error);
    });
  }
}

function enqueue(queued: Queued): void {
  if (stopping) return;
  queue.push(queued);
  if (!running) startDraining();
}

function take(line: string, config: Config): void {
  const read = readRequest(line);
  switch (read.kind) {
    case "blank":
      return;
    case "unanswerable":
      log.error("not answered, a line with", read.reason);
      return;
    case "invalid":
      enqueue({ id: read.id, respond: async () => ({ id: read.id, ok: false, error: "invalid_request" }) });
      return;
    case "request":
      enqueue({ id: read.request.id, respond: () => run(read.request, config) });
      return;
  }
}

export function startDaemon(config: Config): void {
  lines = readline.createInterface({ input: process.stdin });
  lines.on("line", (line) => take(line, config));
  lines.on("close", () => {
    if (!stopping) stop("stdin closed");
  });
  process.stdout.on("error", (error) => {
    // Swift is gone: a further write would only fail again.
    stdoutGone = true;
    log.error("stdout gone:", error.message);
    if (!stopping) stop("stdout gone");
  });
}
