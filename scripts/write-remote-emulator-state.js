#!/usr/bin/env node
/**
 * Sets remote-emulator's state (the mock King of Time's).
 * Usage:
 *   node scripts/write-remote-emulator-state.js authenticated true|false
 *   node scripts/write-remote-emulator-state.js valid-credentials true|false
 *   node scripts/write-remote-emulator-state.js timecard <state> [startHH:mm] [endHH:mm]
 *   node scripts/write-remote-emulator-state.js fault <fault>|none
 */
"use strict";

const state = require("../remote-emulator/state");

const USAGE = [
  "Usage:",
  "  authenticated true|false",
  "  valid-credentials true|false",
  `  timecard ${state.TIMECARD_STATES.join(" | ")} [startHH:mm] [endHH:mm]`,
  `  fault ${state.FAULTS.join(" | ")} | none`,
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
    case "timecard":
      if (!state.TIMECARD_STATES.includes(value)) fail(`Unknown timecard state: ${value}`);
      state.write("timecard", state.timecardFor(value, ...times));
      break;
    case "fault":
      if (value !== "none" && !state.FAULTS.includes(value)) fail(`Unknown fault: ${value}`);
      state.write("fault", { fault: value === "none" ? null : value });
      break;
    default:
      fail(`Unknown command: ${command}`);
  }
  console.log(`remote-emulator: ${command} ${[value, ...times].join(" ")}`);
}

main();
