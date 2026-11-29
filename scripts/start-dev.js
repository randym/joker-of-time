"use strict";

const path = require("path");
const fs = require("fs");
const net = require("net");
const { spawn, execSync } = require("child_process");
const chokidar = require("chokidar");

function isPortInUse(port) {
  return new Promise((resolve) => {
    const s = net.createConnection(port, "127.0.0.1");
    s.on("connect", () => {
      s.destroy();
      resolve(true);
    });
    s.on("error", () => resolve(false));
  });
}

const rootDir = path.resolve(__dirname, "..");
const envLocalPath = path.join(rootDir, ".env.local");

function loadEnvLocal() {
  const env = {};
  if (!fs.existsSync(envLocalPath)) return env;
  const raw = fs.readFileSync(envLocalPath, "utf8");
  for (const line of raw.split("\n")) {
    const trimmed = line.trim();
    if (!trimmed || trimmed.startsWith("#")) continue;
    const eq = trimmed.indexOf("=");
    if (eq === -1) continue;
    const key = trimmed.slice(0, eq).trim();
    const value = trimmed.slice(eq + 1).trim().replace(/^["']|["']$/g, "");
    env[key] = value;
  }
  return env;
}

const MOCK_PORT = Number({ ...process.env, ...loadEnvLocal() }.MOCK_PORT || 4301);

function run(cmd, args, opts = {}) {
  return new Promise((resolve, reject) => {
    const child = spawn(cmd, args, {
      cwd: rootDir,
      stdio: "inherit",
      shell: false,
      ...opts,
    });
    child.on("exit", (code) => (code === 0 ? resolve() : reject(new Error(`exit ${code}`))));
    child.on("error", reject);
  });
}

function runAsync(cmd, args, opts = {}) {
  const child = spawn(cmd, args, {
    cwd: rootDir,
    stdio: opts.stdio ?? "inherit",
    shell: false,
    ...opts,
  });
  return child;
}

let mockProcess = null;
let swiftProcess = null;

function startMock() {
  if (mockProcess) {
    mockProcess.kill("SIGTERM");
    mockProcess = null;
  }
  isPortInUse(MOCK_PORT).then((inUse) => {
    if (inUse) {
      console.log("[start-dev] Mock server already running on port " + MOCK_PORT + ".");
      return;
    }
    const env = { ...process.env, ...loadEnvLocal() };
    console.log("[start-dev] Starting mock KOT server on port " + MOCK_PORT + "...");
    mockProcess = runAsync("node", [path.join(rootDir, "scripts", "serve-remote-emulator.js")], { env: { ...env, MOCK_PORT: String(MOCK_PORT) }, stdio: "inherit" });
    mockProcess.on("exit", (code) => {
      if (mockProcess && code !== 0) {
        console.log("[start-dev] Mock server exited: " + code);
        if (code === 1) {
          isPortInUse(MOCK_PORT).then((inUse) => {
            if (inUse) console.log("[start-dev] Port " + MOCK_PORT + " is in use — mock server may already be running.");
          });
        }
      }
      mockProcess = null;
    });
  });
}

function stopSwift() {
  return new Promise((resolve) => {
    if (!swiftProcess) {
      resolve();
      return;
    }
    const p = swiftProcess;
    swiftProcess = null;
    p.once("exit", () => resolve());
    p.kill("SIGTERM");
    setTimeout(() => resolve(), 5000);
  });
}

function getSwiftBuildBinPath() {
  try {
    const out = execSync("swift build -c debug --show-bin-path", {
      encoding: "utf8",
      cwd: rootDir,
    }).trim();
    return out || null;
  } catch {
    return null;
  }
}

function copyLocalizationToBuildDir() {
  const locDir = path.join(rootDir, "Localization");
  const buildDir = getSwiftBuildBinPath();
  if (!fs.existsSync(locDir) || !buildDir || !fs.existsSync(buildDir)) return;
  try {
    const dirs = fs.readdirSync(locDir).filter((n) => n.endsWith(".lproj"));
    for (const name of dirs) {
      const src = path.join(locDir, name);
      const dest = path.join(buildDir, name);
      if (!fs.statSync(src).isDirectory()) continue;
      if (!fs.existsSync(dest)) fs.mkdirSync(dest, { recursive: true });
      for (const f of fs.readdirSync(src)) {
        fs.copyFileSync(path.join(src, f), path.join(dest, f));
      }
    }
  } catch (e) {
    console.warn("[start-dev] Could not copy localization:", e.message);
  }
}

// Where King of Time is for the app, from .env.local, into the debug binary's folder, which is its bundle's place.
function writeSiteJson() {
  const buildDir = getSwiftBuildBinPath();
  if (!buildDir) return Promise.reject(new Error("swift build --show-bin-path named no folder for site.json"));
  return run("node", ["scripts/write-site-json.js", "local", buildDir]);
}

function startSwift() {
  copyLocalizationToBuildDir();
  const swiftEnv = { ...process.env, ...loadEnvLocal() };
  console.log("[start-dev] Running Swift app (site.json from .env.local)...");
  swiftProcess = runAsync("swift", ["run", "JokerOfTime"], { env: swiftEnv });
  swiftProcess.on("exit", (code) => {
    if (swiftProcess) console.log("[start-dev] Swift app exited:", code);
    swiftProcess = null;
  });
}

// A site.json that can't be written leaves the running app as it is.
function restartSwift() {
  writeSiteJson()
    .then(() => stopSwift())
    .then(() => startSwift())
    .catch((err) => console.error("[start-dev]", err.message));
}

function main() {
  run("swift", ["build", "-c", "debug"])
    .catch(() => {})
    .then(() => writeSiteJson())
    .then(() => {
      startMock();
      setTimeout(() => startSwift(), 800);

      // Swift rebuild is triggered only when tmp/swift-rebuild.trigger is touched (e.g. after you finish editing Sources/).
      const triggerDir = path.join(rootDir, "tmp");
      const swiftRebuildTrigger = path.join(triggerDir, "swift-rebuild.trigger");
      if (!fs.existsSync(triggerDir)) fs.mkdirSync(triggerDir, { recursive: true });
      fs.writeFileSync(swiftRebuildTrigger, new Date().toISOString() + "\n", "utf8");

      const onTriggerChange = () => {
        console.log("[start-dev] Swift rebuild trigger — stopping Swift app, then starting new one.");
        restartSwift();
      };

      chokidar
        .watch(swiftRebuildTrigger, { ignoreInitial: true })
        .on("all", () => onTriggerChange());

      // Don't watch remote-emulator: the server serves files from disk, so edits are reflected on the next request without restarting.
      console.log("[start-dev] Swift restart: only on touch tmp/swift-rebuild.trigger.");
    })
    .catch((err) => {
      console.error("[start-dev]", err.message);
      process.exit(1);
    });
}

function cleanup() {
  if (mockProcess) {
    mockProcess.kill("SIGTERM");
    mockProcess = null;
  }
  if (swiftProcess) {
    swiftProcess.kill("SIGTERM");
    swiftProcess = null;
  }
  process.exit(0);
}

process.on("SIGINT", cleanup);
process.on("SIGTERM", cleanup);

main();
