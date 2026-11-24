#!/usr/bin/env node
/**
 * Serves remote-emulator, the local stand-in for King of Time: the recorder (My Recorder) at /recorder/, its gateway,
 * the timecard its menu leads to, and the admin side at /admin (remote-emulator/admin/side.js), answering as the real recorder's script expects
 * (mock-site/reference/js/main.min.js). State comes from remote-emulator/state.js; each gateway request is logged as
 * "[remote-emulator] gateway <kind>", which scripts/check-helper.js reads. Dev and checks only.
 */
"use strict";

const crypto = require("crypto");
const http = require("http");
const fs = require("fs");
const path = require("path");
const state = require("../remote-emulator/state");
const rows = require("../remote-emulator/rows");
const admin = require("../remote-emulator/admin/side");

const PORT = parseInt(process.env.MOCK_PORT || "4301", 10);
const ROOT = path.join(__dirname, "..", "remote-emulator");
const GATEWAY_PATH = "/gateway/bprgateway";
const NO_CACHE = { "Cache-Control": "no-store" };
const CONTENT_TYPES = { ".html": "text/html; charset=utf-8", ".js": "application/javascript; charset=utf-8" };
const RECORDER_FAULT_STATUS = { "recorder-403": 403, "recorder-404": 404, "recorder-503": 503 };
// What a fault adds to the recorder page's head.
const RECORDER_HEAD_FOR_FAULT = {
  // The punch buttons stay visible but take no clicks, as under something drawn over them.
  "punch-buttons-covered": "<style>ul#buttons li { pointer-events: none; }</style>",
  // The sign-in posted to a gateway neither https nor loopback by the helper's rule; 127.0.0.2 is the system's own
  // loopback, so nothing would leave the machine even if the helper let it go.
  "sign-in-gateway-insecure": `<script>window.SIGN_IN_GATEWAY = "http://127.0.0.2:${PORT}${GATEWAY_PATH}";</script>`,
};

function dialog(message) {
  return (
    '<div class="htBlock-dialog_wrapper"><div class="htBlock-dialog"><div class="htBlock-dialog_message htBlock-info">' +
    `<div>${message}</div></div></div></div>`
  );
}

const TIMECARD_DIALOG_FOR_FAULT = {
  "timecard-other-dialog": dialog("Your request has been sent."),
  "timecard-session-expired-over-table": dialog("Your session has expired. Please sign in again."),
};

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

// The account an OK answers with, its tokens new; with no name to show, the recorder saves the sign-in and draws
// nothing.
function userData(fault, withName = true) {
  issued = { tokenA: newToken(), tokenB: newToken(), userToken: issued ? issued.userToken : newToken() };
  return {
    token: { token_a: issued.tokenA, token_b: issued.tokenB, token_f: newToken() },
    user: { user_token: issued.userToken, name: withName ? "山田 太郎" : "" },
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
  if (fields.get("page_id") === "get_environment") return "environment";
  if (fields.get("page_id") === "account_verify") return "sign-in";
  if (fields.has("record_timestamp")) return "resend";
  if (fields.has("credential_code")) return "punch";
  if (fields.has("input_hash")) return "timecard-link";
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
  return { result: "OK", user_data: userData(fault, fault !== "sign-in-ok-without-name") };
}

function answerFor(kind, fields) {
  const fault = state.read("fault").fault;
  switch (kind) {
    case "environment":
      return { answer: { result: "OK", environment: {} } };
    case "sign-in":
      if (fault === "sign-in-998") return { answer: { result: "NG", code: "998" } };
      return { answer: signIn(fields, fault), held: fault === "sign-in-held" };
    case "load-check":
      if (fault === "load-check-998") return { answer: { result: "NG", code: "998" } };
      if (!state.read("authentication").authenticated || !carriesLatest(fields, "tokenA")) {
        return { answer: { result: "NG", code: "001" } };
      }
      return { answer: { result: "OK", user_data: userData(fault) } };
    case "timecard-link":
      if (fault === "timecard-link-ng") return { answer: { result: "NG", code: "999" } };
      return {
        answer: { result: "OK", location: "timecard/", params: "?page_id=/working/monthly_individual_working_list" },
        held: fault === "timecard-link-held",
      };
    case "punch":
      if (fault === "punch-998") return { answer: { result: "NG", code: "998" } };
      if (fault === "punch-redirected") return { redirected: true };
      if (!isPunchAsSent(fields)) return { answer: { result: "NG", code: "999" } };
      recordPunch(fields.get("id"));
      return { answer: { result: "OK" }, held: fault === "punch-held" };
    case "resend":
      recordPunch(fields.get("id"));
      return { answer: { result: "OK" } };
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

function serveFile(response, filePath) {
  response.writeHead(200, { "Content-Type": CONTENT_TYPES[path.extname(filePath)], ...NO_CACHE });
  response.end(fs.readFileSync(filePath));
}

function serveRecorder(response) {
  const fault = state.read("fault").fault;
  if (fault === "recorder-503-empty") {
    response.writeHead(503);
    response.end();
    return;
  }
  const status = RECORDER_FAULT_STATUS[fault];
  if (status) {
    // An error page with a body, as a real server sends: Chromium fails the navigation on an empty error answer.
    response.writeHead(status, { "Content-Type": CONTENT_TYPES[".html"], ...NO_CACHE });
    response.end(`<!DOCTYPE html><title>${status}</title><h1>${status}</h1>`);
    return;
  }
  const page = fs.readFileSync(path.join(ROOT, "recorder", "index.html"), "utf8");
  response.writeHead(200, { "Content-Type": CONTENT_TYPES[".html"], ...NO_CACHE });
  const head = RECORDER_HEAD_FOR_FAULT[fault];
  response.end(head ? page.replace("</head>", `${head}</head>`) : page);
}

function serveTimecard(response) {
  if (state.read("fault").fault === "timecard-session-expired") {
    serveFile(response, path.join(ROOT, "timecard", "session-expired.html"));
    return;
  }
  const template = fs.readFileSync(path.join(ROOT, "timecard", "index.html"), "utf8");
  const shownDialog = TIMECARD_DIALOG_FOR_FAULT[state.read("fault").fault] || "";
  response.writeHead(200, { "Content-Type": CONTENT_TYPES[".html"], ...NO_CACHE });
  response.end(template.replace("{{dialog}}", shownDialog).replace("{{rows}}", rows.monthRows(new Date(), state.read("timecard"))));
}

const server = http.createServer((request, response) => {
  const pathname = new URL(request.url || "/", "http://127.0.0.1").pathname;
  console.log("[remote-emulator]", request.method, pathname);
  if (request.method === "POST" && pathname === GATEWAY_PATH) return answerGateway(request, response);
  if (request.method === "GET" && pathname === "/recorder/") return serveRecorder(response);
  if (request.method === "GET" && pathname === "/recorder/recorder.js") {
    return serveFile(response, path.join(ROOT, "recorder", "recorder.js"));
  }
  if (request.method === "GET" && pathname === "/timecard/") return serveTimecard(response);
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
  console.log(`[remote-emulator] Mock King of Time recorder at http://127.0.0.1:${port}/recorder/, admin at /admin`);
  console.log(
    "[remote-emulator] State: node scripts/write-remote-emulator-state.js authenticated | valid-credentials | password | timecard | yesterday | period | fault"
  );
});
