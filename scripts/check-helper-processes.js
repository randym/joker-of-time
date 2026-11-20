"use strict";

/**
 * The check's processes (scripts/check-helper.js): the mock King of Time on a free port, with every line it prints
 * kept, and the helper's daemon driven over stdio as the Swift app will.
 */
const { spawn } = require("child_process");
const net = require("net");
const path = require("path");
const readline = require("readline");

const rootDir = path.resolve(__dirname, "..");
const ANSWER_DEADLINE_MS = 120000;
const MOCK_START_DEADLINE_MS = 10000;

const mockLog = [];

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

function startDaemon(bundle, recorderUrl) {
  const daemon = spawn("node", ["-r", path.join(__dirname, "check-helper-chromium.js"), bundle], {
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

function mockLines(text) {
  return mockLog.filter((line) => line.includes(text)).length;
}

module.exports = { freePort, startMock, startDaemon, mockLines };
