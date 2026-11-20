/**
 * Preloaded into the helper by scripts/check-helper.js (node -r): the box has no WebKit, so the helper's WebKit
 * launch starts the box's Chromium instead. The shipped code stays WebKit.
 */
"use strict";

const playwright = require("playwright");

const CHROMIUM = "/usr/bin/chromium";

playwright.webkit.launch = (options) => playwright.chromium.launch({ ...options, executablePath: CHROMIUM });
