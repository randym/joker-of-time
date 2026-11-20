#!/usr/bin/env node
/**
 * The helper's check against the mock King of Time (remote-emulator). It builds the helper unbaked with its logs,
 * starts the mock on a free port, and drives one daemon over stdio as the Swift app will: every mock state with every
 * command, then one case per decision the matrix can't reach. Runs in the box on its Chromium: the preload
 * (scripts/check-helper-chromium.js) swaps WebKit's launch, and the shipped code stays WebKit.
 * Usage: yarn check:helper   (about three minutes, most of it five cases waiting out one of the helper's bounds)
 */
"use strict";

const { spawn, execFileSync } = require("child_process");
const fs = require("fs");
const net = require("net");
const os = require("os");
const path = require("path");
const readline = require("readline");

const rootDir = path.resolve(__dirname, "..");
const workDir = fs.mkdtempSync(path.join(os.tmpdir(), "check-helper-"));
process.env.MOCK_STATE_DIR = path.join(workDir, "state");
const state = require("../remote-emulator/state");

const LOGIN = "check-user";
const SENTINEL_PASSWORD = "sentinel-password-7f3a";
const ANSWER_DEADLINE_MS = 120000;
const MOCK_START_DEADLINE_MS = 10000;

const failures = [];
let mockLog = [];

function check(name, passed, detail) {
  console.log(`${passed ? "ok  " : "FAIL"} ${name}${passed ? "" : `: ${detail}`}`);
  if (!passed) failures.push(name);
}

function freePort() {
  return new Promise((resolve) => {
    const server = net.createServer().listen(0, "127.0.0.1", () => {
      const { port } = server.address();
      server.close(() => resolve(port));
    });
  });
}

// Every case needs the mock: one that dies or never comes up fails the check at once, with its stderr.
function startMock(port) {
  const mock = spawn("node", [path.join(rootDir, "scripts", "serve-remote-emulator.js")], {
    env: { ...process.env, MOCK_PORT: String(port) },
  });
  let stderr = "";
  mock.stderr.on("data", (chunk) => (stderr += chunk));
  return new Promise((resolve, reject) => {
    const fail = (reason) => {
      clearTimeout(deadline);
      mock.kill();
      reject(new Error(`the mock did not start (${reason})${stderr ? `:\n${stderr}` : ""}`));
    };
    const deadline = setTimeout(() => fail(`not up in ${MOCK_START_DEADLINE_MS} ms`), MOCK_START_DEADLINE_MS);
    const onExit = (code) => fail(`exited ${code}`);
    const onError = (error) => fail(error.message);
    mock.once("exit", onExit);
    mock.once("error", onError);
    readline.createInterface({ input: mock.stdout }).on("line", (line) => {
      mockLog.push(line);
      if (!line.includes("Mock King of Time recorder at")) return;
      clearTimeout(deadline);
      mock.off("exit", onExit);
      mock.off("error", onError);
      resolve(mock);
    });
  });
}

function startDaemon(recorderUrl) {
  const daemon = spawn("node", ["-r", path.join(__dirname, "check-helper-chromium.js"), path.join(workDir, "dist", "cli.js")], {
    env: { ...process.env, KOT_RECORDER_URL: recorderUrl, JOT_DEV: "1", NODE_PATH: path.join(rootDir, "node_modules") },
  });
  const answers = [];
  const waiting = new Map();
  let stderr = "";
  daemon.stderr.on("data", (chunk) => (stderr += chunk));
  readline.createInterface({ input: daemon.stdout }).on("line", (line) => {
    const answer = JSON.parse(line);
    answers.push(answer);
    waiting.get(answer.id)?.(answer);
  });
  const answerTo = (id) =>
    new Promise((resolve, reject) => {
      waiting.set(id, resolve);
      setTimeout(() => reject(new Error(`no answer to ${id} in ${ANSWER_DEADLINE_MS} ms`)), ANSWER_DEADLINE_MS);
    });
  const exited = new Promise((resolve) => daemon.on("exit", (code) => resolve(code)));
  return {
    answers,
    exited,
    stdout: () => answers.map((answer) => JSON.stringify(answer)).join("\n"),
    stderr: () => stderr,
    send: (line) => daemon.stdin.write(line + "\n"),
    ask: (request) => {
      daemon.stdin.write(JSON.stringify(request) + "\n");
      return answerTo(request.id);
    },
    close: () => daemon.stdin.end(),
  };
}

let requestCount = 0;
function request(name, extra = {}) {
  requestCount += 1;
  return { id: `${name}-${requestCount}`, name, ...extra };
}

function authenticate(daemon, password = SENTINEL_PASSWORD) {
  return daemon.ask(request("authenticate", { login: LOGIN, password }));
}

/** Returns the timecard written: its times are taken once, so the answer is checked against the same minute. */
function setMock({ authenticated, validCredentials = true, timecard, yesterday, fault = null }) {
  state.write("fault", { fault });
  state.write("credentials", { valid: validCredentials });
  const written = timecard && { ...state.timecardFor(timecard), ...(yesterday && { yesterday }) };
  if (written) state.write("timecard", written);
  if (authenticated !== undefined) state.write("authentication", { authenticated });
  return written;
}

function mockLines(text) {
  return mockLog.filter((line) => line.includes(text)).length;
}

function today() {
  const now = new Date();
  return `${now.getFullYear()}-${String(now.getMonth() + 1).padStart(2, "0")}-${String(now.getDate()).padStart(2, "0")}`;
}

/** What each command should answer in each mock state: its error, and the timecard it carries, as written before the
 * request or as the mock shows it after the punch. */
function expected(command, { authenticated, validCredentials, timecard }) {
  if (command === "authenticate") return validCredentials ? { ok: true } : { ok: false, error: "invalid_credentials" };
  if (!authenticated) return { ok: false, error: "authentication_required" };
  if (command === "sync") return { ok: true, timecard: "as written" };
  if (command === "clock-in") {
    const clockedIn = timecard === "clocked-in" || timecard === "clocked-out";
    return clockedIn ? { ok: false, error: "already_clocked_in", timecard: "as written" } : { ok: true, timecard: "as punched" };
  }
  if (timecard === "clocked-in") return { ok: true, timecard: "as punched" };
  return { ok: false, error: timecard === "clocked-out" ? "already_clocked_out" : "not_clocked_in", timecard: "as written" };
}

function timecardMatches(timecard, shown, date) {
  return (
    timecard.date === date &&
    timecard.isWorkingDay === shown.workingDay &&
    timecard.clockedInAt === shown.startTime &&
    timecard.clockedOutAt === shown.endTime
  );
}

/** written: the timecard set before the request; date: today as the request was sent; punchesSent: what reached the
 * mock meanwhile, one for a punch and none for anything else. */
function answerMatches(answer, want, { written, date, punchesSent }) {
  if (answer.ok !== want.ok || answer.error !== want.error) return false;
  if (punchesSent !== (want.timecard === "as punched" ? 1 : 0)) return false;
  if (!want.timecard) return answer.timecard === undefined;
  const shown = want.timecard === "as punched" ? state.read("timecard") : written;
  return Boolean(answer.timecard) && timecardMatches(answer.timecard, shown, date);
}

async function runMatrix(daemon) {
  for (const timecard of state.TIMECARD_STATES) {
    for (const authenticated of [true, false]) {
      for (const validCredentials of [true, false]) {
        for (const command of ["authenticate", "sync", "clock-in", "clock-out"]) {
          setMock({ timecard });
          await authenticate(daemon);
          const written = setMock({ authenticated, validCredentials, timecard });
          const date = today();
          const punches = mockLines("gateway punch");
          const answer = await (command === "authenticate" ? authenticate(daemon) : daemon.ask(request(command)));
          const punchesSent = mockLines("gateway punch") - punches;
          const want = expected(command, { authenticated, validCredentials, timecard });
          check(`${command} | ${timecard}, authenticated ${authenticated}, credentials ${validCredentials ? "valid" : "invalid"}`, answerMatches(answer, want, { written, date, punchesSent }), `wanted ${JSON.stringify(want)}, got ${JSON.stringify(answer)}, punches sent ${punchesSent}`);
        }
      }
    }
  }
}

async function signedInAgain(daemon, timecard = "working-not-clocked-in") {
  setMock({ timecard });
  await authenticate(daemon);
}

async function linesOutOfStep(daemon) {
  await signedInAgain(daemon);
  setMock({ authenticated: true });
  const before = daemon.answers.length;
  daemon.send("");
  daemon.send("not json");
  daemon.send(JSON.stringify({ id: "bad-request", name: "nope" }));
  const sync = request("sync");
  await daemon.ask(sync);
  const answers = daemon.answers.slice(before);
  const ids = answers.map((answer) => answer.id).join(",");
  check("lines out of step: a bad line is answered in its turn, with its id", ids === `bad-request,${sync.id}` && answers[0].error === "invalid_request", JSON.stringify(answers));
}

async function noSavedSignIn(daemon) {
  setMock({ validCredentials: false, timecard: "working-not-clocked-in" });
  await authenticate(daemon);
  setMock({ authenticated: true });
  const answer = await daemon.ask(request("sync"));
  check("no saved sign-in (the account window): authentication_required", answer.error === "authentication_required", JSON.stringify(answer));
}

async function pageAnswers(daemon) {
  await signedInAgain(daemon);
  const cases = [
    ["recorder-403", "server_error"],
    ["recorder-404", "not_found"],
    ["recorder-503", "server_error"],
    ["recorder-503-empty", "server_error"],
    // A site failing must not send the user back to sign in.
    ["load-check-998", "server_error"],
    // Only an OK answer moves the recorder to the timecard; one that stays runs out the step's bound.
    ["timecard-link-ng", "timeout"],
    ["timecard-session-expired", "authentication_required"],
    ["timecard-session-expired-over-table", "authentication_required"],
  ];
  for (const [fault, error] of cases) {
    setMock({ authenticated: true, fault });
    const answer = await daemon.ask(request("sync"));
    check(`${fault}: ${error}`, answer.error === error, JSON.stringify(answer));
  }
  setMock({ authenticated: true, fault: "timecard-other-dialog" });
  const date = today();
  const read = await daemon.ask(request("sync"));
  check("another dialog over a readable timecard: the timecard read", read.ok && read.timecard?.date === date, JSON.stringify(read));
}

async function signInFailures(daemon) {
  setMock({ timecard: "working-not-clocked-in", fault: "sign-in-998" });
  const failing = await authenticate(daemon);
  check("sign-in answered 998: server_error, not invalid_credentials", failing.error === "server_error", JSON.stringify(failing));
  setMock({ timecard: "working-not-clocked-in", fault: "sign-in-held" });
  const held = await authenticate(daemon);
  check("sign-in held past the bound: timeout, not invalid_credentials", held.error === "timeout", JSON.stringify(held));
  // Sent, the request would be refused at 127.0.0.2 and answer site_unreachable; refused first, it is unknown.
  setMock({ timecard: "working-not-clocked-in", fault: "sign-in-gateway-insecure" });
  const insecure = await authenticate(daemon);
  check("a sign-in gateway neither https nor loopback: the request refused before it leaves", insecure.error === "unknown", JSON.stringify(insecure));
}

async function heldBeforeTheClick(daemon) {
  await signedInAgain(daemon);
  setMock({ authenticated: true, timecard: "working-not-clocked-in", fault: "timecard-link-held" });
  const punches = mockLines("gateway punch");
  const answer = await daemon.ask(request("clock-in"));
  const sent = mockLines("gateway punch") - punches;
  check("an answer held before the click: timeout, and no punch sent", answer.error === "timeout" && sent === 0 && state.read("timecard").startTime === null, `${JSON.stringify(answer)}, punches sent ${sent}`);
}

async function punchButtonCovered(daemon) {
  await signedInAgain(daemon);
  setMock({ authenticated: true, timecard: "working-not-clocked-in", fault: "punch-buttons-covered" });
  const punches = mockLines("gateway punch");
  const answer = await daemon.ask(request("clock-in"));
  const sent = mockLines("gateway punch") - punches;
  check("a punch button a click can't reach: timeout, not punch_unconfirmed, and no punch sent", answer.error === "timeout" && sent === 0, `${JSON.stringify(answer)}, punches sent ${sent}`);
}

// The recorder saves an unanswered punch only at its own 60 s timeout, after the helper has closed the page: the
// guard against a resend is the 998 case's.
async function punchLeftUnanswered(daemon) {
  await signedInAgain(daemon);
  setMock({ authenticated: true, timecard: "working-not-clocked-in", fault: "punch-held" });
  const answer = await daemon.ask(request("clock-in"));
  check("a punch left unanswered: punch_unconfirmed, with no timecard from before the click", answer.error === "punch_unconfirmed" && answer.timecard === undefined, JSON.stringify(answer));
}

async function punchAnswered998(daemon) {
  await signedInAgain(daemon);
  setMock({ authenticated: true, timecard: "working-not-clocked-in", fault: "punch-998" });
  const answer = await daemon.ask(request("clock-in"));
  setMock({ authenticated: true });
  const resends = mockLines("gateway resend");
  const next = await daemon.ask(request("clock-in"));
  const resent = mockLines("gateway resend") - resends;
  check("a punch answered 998: punch_unconfirmed, and the next clock command resends nothing", answer.error === "punch_unconfirmed" && next.ok && resent === 0, `${JSON.stringify(answer)} then ${JSON.stringify(next)}, resent ${resent}`);
}

async function shiftsPastMidnight(daemon) {
  // On the 1st, yesterday is on last month's page, which the helper doesn't read (the contract).
  const yesterdayShown = new Date().getDate() > 1;
  await signedInAgain(daemon);
  setMock({ authenticated: true, timecard: "working-not-clocked-in", yesterday: { startTime: "22:00", endTime: null } });
  const date = today();
  const open = await daemon.ask(request("clock-out"));
  const clockedOut = yesterdayShown ? open.ok && open.timecard?.date === date : open.error === "not_clocked_in";
  check(`a shift open since yesterday, clocked out after midnight: ${yesterdayShown ? "ok" : "not_clocked_in on the 1st"}`, clockedOut, JSON.stringify(open));
  await signedInAgain(daemon);
  setMock({ authenticated: true, timecard: "working-not-clocked-in", yesterday: { startTime: "22:00", endTime: "06:00" } });
  const closed = await daemon.ask(request("clock-out"));
  check("nothing open today or since yesterday: not_clocked_in", closed.error === "not_clocked_in", JSON.stringify(closed));
  await signedInAgain(daemon);
  setMock({ authenticated: true, timecard: "clocked-out", yesterday: { startTime: "22:00", endTime: null } });
  const done = await daemon.ask(request("clock-out"));
  check("clocked in and out today, a shift still open since yesterday: already_clocked_out", done.error === "already_clocked_out", JSON.stringify(done));
}

async function stdinClosedMidPunch(recorderUrl) {
  const daemon = startDaemon(recorderUrl);
  await signedInAgain(daemon);
  setMock({ authenticated: true, timecard: "working-not-clocked-in" });
  const punch = request("clock-in");
  daemon.send(JSON.stringify(punch));
  daemon.send(JSON.stringify(request("sync")));
  daemon.close();
  const code = await daemon.exited;
  const answered = daemon.answers.find((answer) => answer.id === punch.id);
  check("stdin closed mid-punch: the punch answered, the queued command dropped, the browser closed, exit 0", code === 0 && answered?.ok === true && daemon.answers.length === 2, `exit ${code}, ${JSON.stringify(daemon.answers)}`);
  return daemon;
}

async function insecureUrlRefused() {
  const daemon = startDaemon("http://example.com/recorder/");
  const code = await daemon.exited;
  check("KOT_RECORDER_URL neither https nor loopback: the daemon refuses to start", code === 2 && daemon.answers.length === 0, `exit ${code}`);
}

async function siteUnreachable(daemon, mock) {
  setMock({ authenticated: true });
  const stopped = new Promise((resolve) => mock.on("exit", resolve));
  mock.kill();
  await stopped;
  const answer = await daemon.ask(request("sync"));
  check("the mock stopped: site_unreachable", answer.error === "site_unreachable", JSON.stringify(answer));
}

function nothingLeaked(daemons) {
  const output = daemons.map((daemon) => daemon.stdout() + daemon.stderr()).join("\n");
  check("the password appears nowhere on stdout or stderr", !output.includes(SENTINEL_PASSWORD), "found the sentinel password");
  check("no listener-leak warning", !output.includes("MaxListenersExceededWarning"), "MaxListenersExceededWarning on stderr");
}

async function aliveToTheEnd(daemon) {
  daemon.close();
  const code = await daemon.exited;
  check("one daemon answered every case (an unhandled rejection would have ended it), exit 0 on stdin close", code === 0, `exit ${code}`);
}

async function runCases(daemon, recorderUrl, mock) {
  await linesOutOfStep(daemon);
  await noSavedSignIn(daemon);
  await pageAnswers(daemon);
  await signInFailures(daemon);
  await heldBeforeTheClick(daemon);
  await punchButtonCovered(daemon);
  await punchLeftUnanswered(daemon);
  await punchAnswered998(daemon);
  await shiftsPastMidnight(daemon);
  const closedEarly = await stdinClosedMidPunch(recorderUrl);
  await insecureUrlRefused();
  await siteUnreachable(daemon, mock);
  nothingLeaked([daemon, closedEarly]);
  await aliveToTheEnd(daemon);
}

async function main() {
  execFileSync("node", ["scripts/build-dist.js"], { cwd: rootDir, env: { ...process.env, OUT_DIR: path.join(workDir, "dist"), KEEP_LOG: "1" }, stdio: "ignore" });
  const port = await freePort();
  const mock = await startMock(port);
  const recorderUrl = `http://127.0.0.1:${port}/recorder/`;
  const daemon = startDaemon(recorderUrl);
  try {
    await runMatrix(daemon);
    await runCases(daemon, recorderUrl, mock);
  } finally {
    mock.kill();
  }
  console.log(failures.length === 0 ? "\nAll checks passed." : `\n${failures.length} failed:\n  ${failures.join("\n  ")}`);
  process.exit(failures.length === 0 ? 0 : 1);
}

if (require.main === module) {
  main().catch((error) => {
    console.error("check-helper:", error.message);
    process.exit(1);
  });
}
