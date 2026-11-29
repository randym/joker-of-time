#!/usr/bin/env node
/**
 * Writes site.json, where King of Time is for the app, from .env.<environment> at the repo root:
 * {"recorder": KOT_RECORDER_URL, "admin": KOT_ADMIN_URL, "login": KOT_LOGIN_URL}. The app reads the addresses from it
 * alone and never makes one up, so a missing or refused address stops the build here. The rule is the app's own
 * (HelperClient's SiteAddresses), which still decides at launch: https, or http when all three are on this machine, as
 * the mock is.
 * Usage: node scripts/write-site-json.js <environment> <folder>   (e.g. production dist)
 */
const fs = require("fs");
const path = require("path");

const ADDRESSES = { recorder: "KOT_RECORDER_URL", admin: "KOT_ADMIN_URL", login: "KOT_LOGIN_URL" };
const ON_THIS_MACHINE = new Set(["127.0.0.1", "localhost", "::1"]);

function fail(message) {
  console.error(message);
  process.exit(1);
}

function readEnvironment(envFile) {
  const vars = {};
  for (const line of fs.readFileSync(envFile, "utf8").split("\n")) {
    const trimmed = line.trim();
    if (!trimmed || trimmed.startsWith("#")) continue;
    const eq = trimmed.indexOf("=");
    if (eq === -1) continue;
    vars[trimmed.slice(0, eq).trim()] = trimmed.slice(eq + 1).trim().replace(/^["']|["']$/g, "");
  }
  return vars;
}

function addressUnder(name, vars, envFile) {
  const value = vars[name];
  if (!value) fail(`No ${name} in ${envFile}: the app would not know where King of Time is.`);
  const address = URL.canParse(value) ? new URL(value) : null;
  if (!address || !address.hostname) fail(`${name} in ${envFile} is not an address with a scheme and a host.`);
  return address;
}

// A URL's hostname keeps an IPv6 address's brackets.
function isOnThisMachine(address) {
  return ON_THIS_MACHINE.has(address.hostname.replace(/^\[|\]$/g, "").toLowerCase());
}

function main() {
  const [environment, folder] = process.argv.slice(2);
  if (!environment || !folder) fail("Usage: node scripts/write-site-json.js <environment> <folder>");
  const rootDir = path.resolve(__dirname, "..");
  const envFile = path.join(rootDir, `.env.${environment}`);
  if (!fs.existsSync(envFile)) fail(`Missing env file: ${envFile}`);
  const vars = readEnvironment(envFile);

  const addresses = Object.values(ADDRESSES).map((name) => [name, addressUnder(name, vars, envFile)]);
  const siteOnThisMachine = addresses.every(([, address]) => isOnThisMachine(address));
  for (const [name, address] of addresses) {
    const secure = address.protocol === "https:" || (address.protocol === "http:" && siteOnThisMachine);
    if (!secure) {
      fail(`${name} in ${envFile} is refused: https only, or http when all three addresses are on this machine (the mock).`);
    }
  }

  const site = Object.fromEntries(Object.entries(ADDRESSES).map(([key, name]) => [key, vars[name]]));
  const siteFile = path.join(path.resolve(folder), "site.json");
  fs.writeFileSync(siteFile, JSON.stringify(site, null, 2) + "\n");
  console.log(`Wrote ${path.relative(rootDir, siteFile)} from .env.${environment} (recorder, admin, login).`);
}

main();
