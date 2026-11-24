#!/usr/bin/env node
/**
 * Serves remote-emulator, the local stand-in for King of Time: the recorder's gateway, answering as the real recorder's
 * script expects (mock-site/reference/js/main.min.js), and the admin side at /admin (remote-emulator/admin/side.js).
 * State comes from remote-emulator/state.js. Each request is logged, and each gateway request as
 * "[remote-emulator] gateway <kind>", which the driver tests read. Dev and tests only.
 */
"use strict";

const crypto = require("crypto");
const http = require("http");
const state = require("../remote-emulator/state");
const admin = require("../remote-emulator/admin/side");

const PORT = parseInt(process.env.MOCK_PORT || "4301", 10);
const GATEWAY_PATH = "/gateway/bprgateway";
const NO_CACHE = { "Cache-Control": "no-store" };

const CLOCK_IN_BUTTON = "1";
const BUTTON_IDS = [CLOCK_IN_BUTTON, "2"];
// What a recorder fault adds to the account's recorder: a punch it asks a password or a photo of.
const RECORDER_FLAGS_FOR_FAULT = {
  "recorder-needs-password": { need_password: "1" },
  "recorder-needs-camera": { use_camera_on_record_flag: "1" },
};
// The tokens of the latest OK: each OK gives new ones, and a check or a punch must carry the latest.
let issued = null;

function newToken() {
  return crypto.randomBytes(12).toString("hex");
}

// The account an OK answers with, its tokens new.
function userData(fault) {
  issued = { tokenA: newToken(), tokenB: newToken(), userToken: issued ? issued.userToken : newToken() };
  return {
    token: { token_a: issued.tokenA, token_b: issued.tokenB, token_f: newToken() },
    user: { user_token: issued.userToken, name: "山田 太郎" },
    timerecorder: {
      time_zone_offset: "32400000",
      record_button: [
        { id: CLOCK_IN_BUTTON, name: "出勤", mark: "1" },
        { id: "2", name: "退勤", mark: "2" },
      ],
      ...RECORDER_FLAGS_FOR_FAULT[fault],
    },
  };
}

function carriesLatest(fields, token) {
  return Boolean(issued) && fields.get("token") === issued[token] && fields.get("user_token") === issued.userToken;
}

// The punch as the recorder's script sends it: the latest punch token, a button of the account's, and a click's
// credential code.
function isPunchAsSent(fields) {
  return carriesLatest(fields, "tokenB") && BUTTON_IDS.includes(fields.get("id")) && fields.get("credential_code") === "40";
}

function requestKind(fields) {
  if (fields.get("page_id") === "account_verify") return "sign-in";
  if (fields.has("credential_code")) return "punch";
  if (fields.has("timerecorder_id")) return "load-check";
  return "unknown";
}

function recordPunch(buttonId) {
  const timecard = state.read("timecard");
  if (buttonId === CLOCK_IN_BUTTON) {
    state.write("timecard", { ...timecard, startTime: state.nowHHmm(), endTime: null });
  } else if (!timecard.startTime && timecard.yesterday && !timecard.yesterday.endTime) {
    // A shift open since yesterday: this mock lands its clock-out on yesterday's row.
    state.write("timecard", { ...timecard, yesterday: { ...timecard.yesterday, endTime: state.nowHHmm() } });
  } else {
    state.write("timecard", { ...timecard, endTime: state.nowHHmm() });
  }
}

function signIn(fields, fault) {
  const { password } = state.read("password");
  if (!state.read("credentials").valid || (password !== null && fields.get("password") !== password)) {
    return { result: "NG", code: "010" };
  }
  state.write("authentication", { authenticated: true });
  return { result: "OK", user_data: userData(fault) };
}

function answerFor(kind, fields) {
  const fault = state.read("fault").fault;
  switch (kind) {
    case "sign-in":
      if (fault === "sign-in-998") return { answer: { result: "NG", code: "998" } };
      return { answer: signIn(fields, fault), held: fault === "sign-in-held" };
    case "load-check":
      if (fault === "load-check-998") return { answer: { result: "NG", code: "998" } };
      if (!state.read("authentication").authenticated || !carriesLatest(fields, "tokenA")) {
        return { answer: { result: "NG", code: "001" } };
      }
      return { answer: { result: "OK", user_data: userData(fault) } };
    case "punch":
      if (fault === "punch-998") return { answer: { result: "NG", code: "998" } };
      if (fault === "punch-redirected") return { redirected: true };
      if (!isPunchAsSent(fields)) return { answer: { result: "NG", code: "999" } };
      recordPunch(fields.get("id"));
      return { answer: { result: "OK" }, held: fault === "punch-held" };
    default:
      return { answer: { result: "NG", code: "999" } };
  }
}

function answerGateway(request, response) {
  let body = "";
  request.on("data", (chunk) => (body += chunk));
  request.on("end", () => {
    const fields = new URLSearchParams(body);
    const kind = requestKind(fields);
    const { answer, held, redirected } = answerFor(kind, fields);
    console.log(`[remote-emulator] gateway ${kind}${held ? " (held)" : ""}${redirected ? " (redirected)" : ""}`);
    // Held: never answered, as a gateway that hangs. The client's own bound decides, so no number here can drift.
    if (held) return;
    // Redirected: back to the gateway, which a client following it would post the same fields to again.
    if (redirected) {
      response.writeHead(307, { Location: GATEWAY_PATH, ...NO_CACHE });
      return response.end();
    }
    response.writeHead(200, { "Content-Type": "application/json", ...NO_CACHE });
    response.end(JSON.stringify(answer));
  });
}

const server = http.createServer((request, response) => {
  const pathname = new URL(request.url || "/", "http://127.0.0.1").pathname;
  console.log("[remote-emulator]", request.method, pathname);
  if (request.method === "POST" && pathname === GATEWAY_PATH) return answerGateway(request, response);
  if (pathname === "/admin" || pathname.startsWith("/admin/")) return admin.handle(request, response, server.address().port);
  // A test's fence: its line, logged above as every request's, comes after every line logged before it.
  if (request.method === "GET" && pathname.startsWith("/__fence/")) {
    response.writeHead(200, { "Content-Type": "text/plain", ...NO_CACHE });
    return response.end("fence");
  }
  response.writeHead(404);
  response.end();
});

// MOCK_PORT=0 listens on a free port: the first line names it.
server.listen(PORT, "127.0.0.1", () => {
  const { port } = server.address();
  console.log(`[remote-emulator] listening on ${port}`);
  console.log(
    `[remote-emulator] The app's addresses for this mock: KOT_RECORDER_URL=http://127.0.0.1:${port}/recorder/ ` +
      `KOT_ADMIN_URL=http://127.0.0.1:${port}/admin KOT_LOGIN_URL=http://localhost:${port}/admin`
  );
  console.log(
    "[remote-emulator] State: node scripts/write-remote-emulator-state.js authenticated | valid-credentials | password | timecard | yesterday | period | fault"
  );
});
