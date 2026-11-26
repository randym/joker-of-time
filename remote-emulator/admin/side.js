"use strict";

/**
 * The mock's admin side, its pages made up in the structure of the saved ones (mock-site/reference/), no value of
 * theirs copied. The sign-in form is served on a second loopback name, localhost, as the real one is on login.ta beside
 * s3.ta, so cookies are kept per host. Its post is answered 307 back to 127.0.0.1, at the timecard's address with the
 * session in it (a 32-character id and a random pair), as the real site's address bar shows it after a sign-in, and
 * must be posted there again: that check is the driver's reading of the 307 (a browser posts the same fields again),
 * not a record of the real site. The re-post is answered as the real site answers it, by a frameset whose one content
 * is a refresh at once to the timecard's address with a new pair; its GET lands on the timecard, which is served again
 * only at that address. Each page carries a new pair in its forms, and a form must carry the latest: the real site may
 * refuse a pair used twice. Each step is logged as "[remote-emulator] admin <step>".
 */
const crypto = require("crypto");
const fs = require("fs");
const path = require("path");
const state = require("../state");
const rows = require("../rows");

const TIMECARD_PAGE_ID = "/working/monthly_individual_working_list";
const SIGN_IN_HIDDEN_FIELDS = { page_id: "/login/login_form", action_id: "1", call_from: "login_form" };
const PAGE_HEADERS = { "Content-Type": "text/html; charset=utf-8", "Cache-Control": "no-store" };
const LETTERS_AND_DIGITS = "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789";

// The cookies the sign-in form gave on the login host, and the session its accepted post opened.
const signInCookies = new Set();
let session = null;

function random(length, characters = "0123456789abcdef") {
  return Array.from(crypto.randomBytes(length), (byte) => characters[byte % characters.length]).join("");
}

function log(step) {
  console.log(`[remote-emulator] admin ${step}`);
}

function page(name, values) {
  let text = fs.readFileSync(path.join(__dirname, `${name}.html`), "utf8");
  for (const [key, value] of Object.entries(values)) text = text.split(`{{${key}}}`).join(value);
  return text;
}

function serve(response, text, headers = {}) {
  response.writeHead(200, { ...PAGE_HEADERS, ...headers });
  response.end(text);
}

function cookie(request, name) {
  const pairs = (request.headers.cookie || "").split(";").map((pair) => pair.trim().split("="));
  const found = pairs.find(([key]) => key === name);
  return found ? found[1] : undefined;
}

function readFields(request) {
  return new Promise((resolve) => {
    let body = "";
    request.on("data", (chunk) => (body += chunk));
    request.on("end", () => resolve(new URLSearchParams(body)));
  });
}

// The login host's address or, under the fault, one on a host the app was not configured with: https on 127.0.0.2,
// the system's own loopback, so nothing would leave the machine even if the app let it go.
function loginAddress(port, foreignUnder) {
  return state.read("fault").fault === foreignUnder ? `https://127.0.0.2:${port}/admin` : `http://localhost:${port}/admin`;
}

function serveSignInForm(response, port, warning = "") {
  const given = random(16);
  signInCookies.add(given);
  const text = page("sign-in", { action: loginAddress(port, "admin-form-action-foreign"), warning });
  serve(response, text, { "Set-Cookie": `login_session=${given}; Path=/; HttpOnly` });
}

// In English only when the request asks for it, as the real site.
function serveExpired(request, response) {
  const english = /^en\b/.test(request.headers["accept-language"] || "");
  const message = english
    ? "Your session has expired. Please sign in again."
    : "セッションの有効期限が切れました。もう一度ログインしてください。";
  serve(response, page("session-expired", { message }));
}

/** The post carries what the served form sends: an account, and its hidden fields as served, page_id twice. */
function isSignInAsServed(fields) {
  if (!fields.get("login_id") || fields.getAll("page_id").length !== 2) return false;
  return Object.entries(SIGN_IN_HIDDEN_FIELDS).every(
    ([name, value]) => fields.has(name) && fields.getAll(name).every((sent) => sent === value)
  );
}

function credentialsAccepted(fields) {
  const { password } = state.read("password");
  return state.read("credentials").valid && (password === null || fields.get("login_password") === password);
}

function newPair() {
  session.pair = { key: random(8, LETTERS_AND_DIGITS), value: random(16, LETTERS_AND_DIGITS) };
  return session.pair;
}

// The timecard's address with the session in it and a new pair, as the real site's address bar shows it.
function newTimecardAddress() {
  const { key, value } = newPair();
  const query = `page_id=${TIMECARD_PAGE_ID}&call_from=individual_view&date_selection_type=1&${key}=${value}`;
  return `/admin/${session.id}?${query}`;
}

function menu() {
  const { key, value } = session.pair;
  const link = `/admin/${session.id}?page_id=${TIMECARD_PAGE_ID}&amp;${key}=${value}`;
  return `<table class="htBlock-header_menuBody_inner"><tr><td><a href="${link}">タイムカード</a></td></tr></table>`;
}

// The timecard, padded by a comment of the bytes given, to answer past a client's cap on a body.
function serveTimecard(response, period, paddingBytes = 0) {
  const today = new Date();
  const timecard = state.read("timecard");
  const [first, last] = rows.periods(today, timecard)[period];
  const { key, value } = newPair();
  const year = String(first.getFullYear());
  const month = String(first.getMonth() + 1);
  const shown = rows.periodRows(first, last, today, timecard);
  const text = page("timecard", { menu: menu(), id: session.id, key, value, year, month, rows: shown });
  serve(response, paddingBytes ? `${text}<!--${"x".repeat(paddingBytes)}-->` : text);
}

// Held while its fault stands, as a page that hangs, then served: a client still waiting reads it and goes on. One
// that gave up has closed the request, and nothing is served.
function holdTimecard(response) {
  const check = setInterval(() => {
    if (state.read("fault").fault === "admin-timecard-held") return;
    clearInterval(check);
    log("timecard released");
    serveTimecard(response, "current");
  }, 50);
  response.on("close", () => clearInterval(check));
}

// The site's address sends the browser on to the login host, as s3.ta sends it to login.ta.
function openAdmin(request, response, url, port) {
  if (url.hostname === "localhost") {
    log("sign-in form");
    return serveSignInForm(response, port);
  }
  if (state.read("fault").fault === "admin-door-expired") {
    log("session expired at the address");
    return serveExpired(request, response);
  }
  log("sent on to the login host");
  response.writeHead(302, { Location: loginAddress(port, "admin-redirect-foreign"), "Cache-Control": "no-store" });
  response.end();
}

async function signIn(request, response, port) {
  const fields = await readFields(request);
  if (state.read("fault").fault === "admin-sign-in-throttled") {
    log("sign-in throttled");
    response.writeHead(429, PAGE_HEADERS);
    return response.end("<!DOCTYPE html><title>429</title><h1>Too Many Requests</h1>");
  }
  const refused =
    !signInCookies.has(cookie(request, "login_session")) ||
    !isSignInAsServed(fields) ||
    state.read("fault").fault === "admin-sign-in-refused" ||
    !credentialsAccepted(fields);
  if (refused) {
    log("sign-in refused");
    return serveSignInForm(response, port, "ログインIDまたはパスワードが正しくありません。");
  }
  session = {
    id: random(32), cookie: random(24), pair: null, signIn: fields.toString(), timecardAddress: null, landed: false,
  };
  log("sign-in accepted");
  // As the real site: a 307 to the host that opens the session, at the timecard's address, so the browser posts the
  // same fields there again.
  const location = `http://127.0.0.1:${port}${newTimecardAddress()}`;
  response.writeHead(307, { Location: location, "Cache-Control": "no-store" });
  response.end();
}

function signInPostedAgain(request, response, url, fields, port) {
  const { key, value } = session.pair;
  if (url.searchParams.get(key) !== value || fields.toString() !== session.signIn) {
    log("sign-in posted again refused");
    return serveExpired(request, response);
  }
  log("sign-in posted again accepted");
  response.setHeader("Set-Cookie", `admin_session=${session.cookie}; Path=/; HttpOnly`);
  serveFrameset(response, port);
}

// What the real site answers the re-post with: a frameset whose one content is a refresh at once to the timecard's
// address with a new pair, which the browser follows with a GET. Under its fault, the refresh names a host the app was
// not configured with, as the login address does under its own.
function serveFrameset(response, port) {
  session.timecardAddress = newTimecardAddress();
  session.landed = false;
  const foreign = state.read("fault").fault === "admin-refresh-foreign";
  const address = foreign ? `https://127.0.0.2:${port}${session.timecardAddress}` : session.timecardAddress;
  log("frameset");
  serve(response, page("frameset", { address }));
}

// The page the sign-in's refresh lands on: the timecard, or the admin page's fault standing; under one, the frameset
// again, its refresh a second one.
function landOnTimecard(request, response, port) {
  const fault = state.read("fault").fault;
  log(`timecard${fault && fault.startsWith("admin-") ? ` (${fault})` : ""}`);
  if (fault === "admin-refresh-again") return serveFrameset(response, port);
  if (fault === "admin-page-expired") return serveExpired(request, response);
  if (fault === "admin-page-unknown") return serve(response, page("unknown", {}));
  if (fault === "admin-page-sign-in-form") return serveSignInForm(response, port);
  if (fault === "admin-timecard-held") return holdTimecard(response);
  if (fault === "admin-timecard-oversized") return serveTimecard(response, "current", state.read("fault").paddingBytes);
  if (fault === "admin-timecard-404") {
    response.writeHead(404, PAGE_HEADERS);
    return response.end("<!DOCTYPE html><title>404</title><h1>404</h1>");
  }
  return serveTimecard(response, "current");
}

// A GET of the timecard, served only at the address the frameset's refresh named, with the session's cookie: the first
// lands on it, a later read gets it again.
function timecardAt(request, response, url, port) {
  if (cookie(request, "admin_session") !== session.cookie) {
    log("timecard without the session's cookie");
    return serveSignInForm(response, port);
  }
  if (url.pathname + url.search !== session.timecardAddress) {
    log("timecard at an address not the refresh's");
    return serveExpired(request, response);
  }
  if (!session.landed) {
    session.landed = true;
    return landOnTimecard(request, response, port);
  }
  log("timecard again");
  return serveTimecard(response, "current");
}

function previousPeriod(request, response, fields, port) {
  const { key, value } = session.pair;
  const asServed = fields.get(key) === value && fields.get("page_id") === TIMECARD_PAGE_ID && fields.has("year");
  if (cookie(request, "admin_session") !== session.cookie || !asServed) {
    log("previous period refused");
    return serveExpired(request, response);
  }
  if (state.read("fault").fault === "admin-form-served-back") {
    log("previous period (admin-form-served-back)");
    return serveSignInForm(response, port);
  }
  log("previous period");
  return serveTimecard(response, "previous");
}

/** Answers a request for /admin or under it. */
async function handle(request, response, port) {
  const url = new URL(request.url || "/", `http://${request.headers.host}`);
  if (url.pathname === "/admin") {
    if (request.method === "GET") return openAdmin(request, response, url, port);
    if (request.method === "POST" && url.hostname === "localhost") return signIn(request, response, port);
  }
  if (!session || url.pathname !== `/admin/${session.id}`) {
    log("a session not open");
    return serveExpired(request, response);
  }
  if (request.method === "GET") return timecardAt(request, response, url, port);
  const fields = await readFields(request);
  if (fields.has("login_id")) return signInPostedAgain(request, response, url, fields, port);
  return previousPeriod(request, response, fields, port);
}

module.exports = { handle };
