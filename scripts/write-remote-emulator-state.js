#!/usr/bin/env node
/**
 * Sets remote-emulator's state (the mock King of Time's).
 * Usage:
 *   node scripts/write-remote-emulator-state.js authenticated true|false
 *   node scripts/write-remote-emulator-state.js valid-credentials true|false
 *   node scripts/write-remote-emulator-state.js password <password>|none
 *   node scripts/write-remote-emulator-state.js timecard <state> [startHH:mm] [endHH:mm]
 *   node scripts/write-remote-emulator-state.js yesterday <startHH:mm> [endHH:mm] | none
 *   node scripts/write-remote-emulator-state.js period month|begins-today
 *   node scripts/write-remote-emulator-state.js fault <fault>|none
 *   node scripts/write-remote-emulator-state.js fault admin-timecard-oversized <padding bytes>
 */
"use strict";

const state = require("../remote-emulator/state");

const USAGE = [
  "Usage:",
  "  authenticated true|false",
  "  valid-credentials true|false",
  "  password <password> | none",
  `  timecard ${state.TIMECARD_STATES.join(" | ")} [startHH:mm] [endHH:mm]`,
  "  yesterday <startHH:mm> [endHH:mm] | none",
  "  period month | begins-today",
  `  fault ${state.FAULTS.join(" | ")} | none`,
  "  fault admin-timecard-oversized <padding bytes>",
].join("\n");

function fail(message) {
  console.error(message);
  console.error(USAGE);
  process.exit(1);
}

function main() {
  const [command, value, ...times] = process.argv.slice(2);
  switch (command) {
    case "authenticated":
      state.write("authentication", { authenticated: value === "true" });
      break;
    case "valid-credentials":
      state.write("credentials", { valid: value === "true" });
      break;
    case "password":
      state.write("password", { password: value === "none" ? null : value });
      break;
    case "timecard":
      if (!state.TIMECARD_STATES.includes(value)) fail(`Unknown timecard state: ${value}`);
      state.write("timecard", state.timecardFor(value, ...times));
      break;
    case "yesterday": {
      const yesterday = value === "none" ? undefined : { startTime: value, endTime: times[0] || null };
      state.write("timecard", { ...state.read("timecard"), yesterday });
      break;
    }
    case "period":
      if (value !== "month" && value !== "begins-today") fail(`Unknown period: ${value}`);
      state.write("timecard", { ...state.read("timecard"), periodBeginsToday: value === "begins-today" });
      break;
    case "fault":
      if (value !== "none" && !state.FAULTS.includes(value)) fail(`Unknown fault: ${value}`);
      state.write("fault", { fault: value === "none" ? null : value, paddingBytes: Number(times[0] || 0) });
      break;
    default:
      fail(`Unknown command: ${command}`);
  }
  console.log(`remote-emulator: ${command} ${[value, ...times].join(" ")}`);
}

main();
