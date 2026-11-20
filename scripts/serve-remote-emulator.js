#!/usr/bin/env node
/**
 * Serves remote-emulator, the local stand-in for King of Time: the recorder (My Recorder) at /recorder/, its gateway,
 * and the timecard its menu leads to, answering as the real recorder's script expects
 * (mock-site/reference/js/main.min.js). State comes from remote-emulator/state.js; each gateway request is logged as
 * "[remote-emulator] gateway <kind>", which scripts/check-helper.js reads. Dev and checks only.
 */
"use strict";

const http = require("http");
const fs = require("fs");
const path = require("path");
const state = require("../remote-emulator/state");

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
const DAY_NAMES = ["日", "月", "火", "水", "木", "金", "土"];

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
const USER_DATA = {
  token: { token_a: "mock-token-a", token_b: "mock-token-b", token_f: "mock-token-f" },
  user: { user_token: "mock-user-token", name: "山田 太郎" },
  timerecorder: {
    record_button: [
      { id: CLOCK_IN_BUTTON, name: "出勤", mark: "1" },
      { id: "2", name: "退勤", mark: "2" },
    ],
  },
};
// Accepted, but with no name to show: the recorder saves the sign-in and draws nothing.
const USER_DATA_WITHOUT_NAME = { ...USER_DATA, user: { ...USER_DATA.user, name: "" } };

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

function signIn(userData) {
  if (!state.read("credentials").valid) return { result: "NG", code: "010" };
  state.write("authentication", { authenticated: true });
  return { result: "OK", user_data: userData };
}

function answerFor(kind, fields) {
  const fault = state.read("fault").fault;
  switch (kind) {
    case "environment":
      return { answer: { result: "OK", environment: {} } };
    case "sign-in":
      if (fault === "sign-in-998") return { answer: { result: "NG", code: "998" } };
      if (fault === "sign-in-ok-without-name") return { answer: signIn(USER_DATA_WITHOUT_NAME) };
      return { answer: signIn(USER_DATA), held: fault === "sign-in-held" };
    case "load-check":
      if (fault === "load-check-998") return { answer: { result: "NG", code: "998" } };
      if (!state.read("authentication").authenticated) return { answer: { result: "NG", code: "001" } };
      return { answer: { result: "OK", user_data: USER_DATA } };
    case "timecard-link":
      if (fault === "timecard-link-ng") return { answer: { result: "NG", code: "999" } };
      return {
        answer: { result: "OK", location: "timecard/", params: "?page_id=/working/monthly_individual_working_list" },
        held: fault === "timecard-link-held",
      };
    case "punch":
      if (fault === "punch-998") return { answer: { result: "NG", code: "998" } };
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
    const { answer, held } = answerFor(kind, fields);
    console.log(`[remote-emulator] gateway ${kind}${held ? " (held)" : ""}`);
    // Held: never answered, as a gateway that hangs. The client's own bound decides, so no number here can drift.
    if (held) return;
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

function pad(number) {
  return String(number).padStart(2, "0");
}

function timeCell(time) {
  return time ? `<span class="specific-normal_record_sign">C</span>${time}<br>` : "";
}

function dayRow(date, [workDayType, startTime, endTime]) {
  const label = `${pad(date.getMonth() + 1)}/${pad(date.getDate())}（${DAY_NAMES[date.getDay()]}）`;
  return [
    "            <tr>",
    '              <td class="htBlock-adjastableTableF_actionRow">...</td>',
    `              <td class="htBlock-scrollTable_day" data-ht-sort-index="WORK_DAY"><p>${label}</p></td>`,
    '              <td class="schedule specific-timecard_schedule" data-ht-sort-index="SCHEDULE"><p>--</p></td>',
    `              <td class="work_day_type" data-ht-sort-index="WORK_DAY_TYPE"><p>${workDayType}</p></td>`,
    `              <td class="start_end_timerecord" data-ht-sort-index="START_TIMERECORD"><p>${timeCell(startTime)}</p></td>`,
    `              <td class="start_end_timerecord" data-ht-sort-index="END_TIMERECORD"><p>${timeCell(endTime)}</p></td>`,
    "            </tr>",
  ].join("\n");
}

// Today as the state says: a working day shows a blank type until its first punch, then 平日.
function todayEntries(timecard) {
  if (!timecard.workingDay) return ["法定外休日", timecard.startTime, timecard.endTime];
  return [timecard.startTime ? "平日" : "", timecard.startTime, timecard.endTime];
}

// The month's other days as the real timecard shows them: weekends off, past weekdays worked, future days blank.
function otherDayEntries(date, today) {
  if (date.getDay() === 0) return ["法定休日", null, null];
  if (date.getDay() === 6) return ["法定外休日", null, null];
  if (date < today) return ["平日", "09:00", "18:00"];
  return ["", null, null];
}

// Only this month's days, as the real page shows one period: on the 1st, yesterday isn't on it.
function dayEntries(date, today, timecard) {
  if (date.getDate() === today.getDate()) return todayEntries(timecard);
  const { yesterday } = timecard;
  if (yesterday && date.getDate() === today.getDate() - 1) return ["平日", yesterday.startTime, yesterday.endTime];
  return otherDayEntries(date, today);
}

function monthRows(today, timecard) {
  const lastDay = new Date(today.getFullYear(), today.getMonth() + 1, 0).getDate();
  const rows = [];
  for (let day = 1; day <= lastDay; day++) {
    const date = new Date(today.getFullYear(), today.getMonth(), day);
    rows.push(dayRow(date, dayEntries(date, today, timecard)));
  }
  return rows.join("\n");
}

function serveTimecard(response) {
  if (state.read("fault").fault === "timecard-session-expired") {
    serveFile(response, path.join(ROOT, "timecard", "session-expired.html"));
    return;
  }
  const template = fs.readFileSync(path.join(ROOT, "timecard", "index.html"), "utf8");
  const shownDialog = TIMECARD_DIALOG_FOR_FAULT[state.read("fault").fault] || "";
  response.writeHead(200, { "Content-Type": CONTENT_TYPES[".html"], ...NO_CACHE });
  response.end(template.replace("{{dialog}}", shownDialog).replace("{{rows}}", monthRows(new Date(), state.read("timecard"))));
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
  response.writeHead(404);
  response.end();
});

server.listen(PORT, "127.0.0.1", () => {
  console.log(`[remote-emulator] Mock King of Time recorder at http://127.0.0.1:${PORT}/recorder/`);
  console.log(
    "[remote-emulator] State: node scripts/write-remote-emulator-state.js authenticated | valid-credentials | timecard | fault"
  );
});
