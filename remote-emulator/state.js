"use strict";

/**
 * remote-emulator's state: one JSON file per fact, read by the server on every request and written by
 * scripts/write-remote-emulator-state.js, the server (sign-in, punches) and the helper's check.
 * MOCK_STATE_DIR moves the files, so the check never overwrites the state yarn start's mock is using.
 */
const fs = require("fs");
const path = require("path");

const DIRECTORY = process.env.MOCK_STATE_DIR ? path.resolve(process.env.MOCK_STATE_DIR) : __dirname;

const DEFAULTS = {
  // Whether the gateway accepts the recorder's saved sign-in on load; a successful sign-in sets it.
  authentication: { authenticated: false },
  // Whether the gateway and the admin form accept the ID and password at sign-in.
  credentials: { valid: true },
  // The password both sign-ins must match, or null for any.
  password: { password: null },
  // Today's row. With `yesterday` ({ startTime, endTime }), yesterday's row too, as a shift past midnight leaves it;
  // without, yesterday shows as the month's other days do. With `periodBeginsToday`, the admin side's period begins
  // today, as on a period's first day, and yesterday is on the period before.
  timecard: { workingDay: true, startTime: null, endTime: null },
  // One of FAULTS, or null; with admin-timecard-oversized, the bytes it pads the timecard by.
  fault: { fault: null, paddingBytes: 0 },
};

const FAULTS = [
  "recorder-403",
  "recorder-404",
  "recorder-503",
  "recorder-503-empty",
  "punch-buttons-covered",
  "load-check-998",
  "sign-in-998",
  "sign-in-gateway-insecure",
  "sign-in-ok-without-name",
  "sign-in-held",
  "timecard-link-ng",
  "timecard-link-held",
  "punch-998",
  "punch-held",
  "punch-redirected",
  "timecard-session-expired",
  "timecard-session-expired-over-table",
  "timecard-other-dialog",
  "admin-redirect-foreign",
  "admin-form-action-foreign",
  "admin-door-expired",
  "admin-sign-in-refused",
  "admin-page-expired",
  "admin-form-served-back",
  "admin-timecard-404",
  "admin-timecard-held",
  "admin-timecard-oversized",
  "recorder-needs-password",
  "recorder-needs-camera",
];

const TIMECARD_STATES = ["not-working", "working-not-clocked-in", "clocked-in", "clocked-out"];

function file(name) {
  return path.join(DIRECTORY, `.${name}-state.json`);
}

function read(name) {
  try {
    return JSON.parse(fs.readFileSync(file(name), "utf8"));
  } catch (error) {
    if (error.code === "ENOENT") return DEFAULTS[name];
    throw error;
  }
}

// Written whole and renamed into place: the server reads on every request, and must never see half a file.
function write(name, value) {
  fs.mkdirSync(DIRECTORY, { recursive: true });
  const partial = path.join(DIRECTORY, `.${name}-${process.pid}-partial-state.json`);
  fs.writeFileSync(partial, JSON.stringify(value, null, 2) + "\n", "utf8");
  fs.renameSync(partial, file(name));
}

function nowHHmm() {
  const now = new Date();
  return String(now.getHours()).padStart(2, "0") + ":" + String(now.getMinutes()).padStart(2, "0");
}

function timecardFor(stateName, startTime, endTime) {
  switch (stateName) {
    case "not-working":
      return { workingDay: false, startTime: null, endTime: null };
    case "working-not-clocked-in":
      return { workingDay: true, startTime: null, endTime: null };
    case "clocked-in":
      return { workingDay: true, startTime: startTime || nowHHmm(), endTime: null };
    case "clocked-out":
      return { workingDay: true, startTime: startTime || "08:54", endTime: endTime || nowHHmm() };
    default:
      throw new Error(`Unknown timecard state: ${stateName} (${TIMECARD_STATES.join(" | ")})`);
  }
}

module.exports = { FAULTS, TIMECARD_STATES, read, write, nowHHmm, timecardFor };
