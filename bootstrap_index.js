"use strict";

const path = require("node:path");
const fs = require("node:fs");
const crypto = require("node:crypto");
const { app, Menu } = require("electron");

const resourcesDir = path.join(__dirname, "..");
const originalAsar = path.join(resourcesDir, "_app.asar");
const originalPackage = require(path.join(originalAsar, "package.json"));
const originalMain = path.join(originalAsar, originalPackage.main);

// Preserve official app identity and base path before loading original entrypoint
app.setName(originalPackage.productName || originalPackage.name);
app.setAppPath(originalAsar);

const dataPath = path.join(resourcesDir, "i18n_data.json");
const runnerPath = path.join(resourcesDir, "i18n_runner.js");

const fileCache = {
  data: { mtimeMs: 0, size: -1, hash: "", parsedJson: "", exact: {} },
  runner: { mtimeMs: 0, size: -1, code: "" },
};
const wcInjectedDataHash = new WeakMap();

function getCachedData() {
  try {
    const st = fs.statSync(dataPath);
    if (st.mtimeMs !== fileCache.data.mtimeMs || st.size !== fileCache.data.size) {
      const buf = fs.readFileSync(dataPath);
      const hash = crypto.createHash("md5").update(buf).digest("hex");
      const obj = JSON.parse(buf.toString("utf-8"));
      fileCache.data = {
        mtimeMs: st.mtimeMs,
        size: st.size,
        hash: hash,
        parsedJson: JSON.stringify(obj),
        exact: (obj && obj.exact) || {},
      };
    }
    return fileCache.data;
  } catch (_) {
    return null;
  }
}

function getCachedRunner() {
  try {
    const st = fs.statSync(runnerPath);
    if (st.mtimeMs !== fileCache.runner.mtimeMs || st.size !== fileCache.runner.size) {
      fileCache.runner = {
        mtimeMs: st.mtimeMs,
        size: st.size,
        code: fs.readFileSync(runnerPath, "utf-8"),
      };
    }
    return fileCache.runner;
  } catch (_) {
    return null;
  }
}

function isLocalAntigravityUrl(u) {
  if (!u || typeof u !== "string") return false;
  if (/^https?:\/\/(?:127\.0\.0\.1|localhost):43196(?:[/?#]|$)/i.test(u)) return false;
  return (
    u.startsWith("http://127.0.0.1:") ||
    u.startsWith("https://127.0.0.1:") ||
    u.startsWith("http://localhost:") ||
    u.startsWith("https://localhost:")
  );
}

async function ensureI18nInjected(wc, isInPage) {
  try {
    if (!wc || wc.isDestroyed() || typeof wc.executeJavaScript !== "function") return;
    const u = typeof wc.getURL === "function" ? wc.getURL() : "";
    if (!isLocalAntigravityUrl(u)) return;

    const dCache = getCachedData();
    if (!dCache) return;

    if (isInPage && wcInjectedDataHash.get(wc) === dCache.hash) {
      wc.executeJavaScript(
        "if (typeof window.__antigravity_translateWholePage === 'function') window.__antigravity_translateWholePage();"
      ).catch(function () {});
      return;
    }

    const state = await wc
      .executeJavaScript(
        "(() => ({ n: !!window.electronNative, b: !!window.__ANTIGRAVITY_I18N_BOOTSTRAPPED__, h: window.__ANTIGRAVITY_I18N_DATA_HASH__ || '' }))()"
      )
      .catch(function () {
        return null;
      });
    if (!state || !state.n) return;

    if (!state.b) {
      const rCache = getCachedRunner();
      if (!rCache) return;
      const fullScript =
        "(function(){\n" +
        "  try {\n" +
        "    if (!window.electronNative || window.__ANTIGRAVITY_I18N_BOOTSTRAPPED__) return;\n" +
        "    window.__ANTIGRAVITY_I18N_BOOTSTRAPPED__ = true;\n" +
        "    window.__ANTIGRAVITY_I18N_DATA_HASH__ = " + JSON.stringify(dCache.hash) + ";\n" +
        "    window.__ANTIGRAVITY_I18N_DATA__ = " + dCache.parsedJson + ";\n" +
        rCache.code + "\n" +
        "  } catch (e) {}\n" +
        "})();";
      await wc.executeJavaScript(fullScript).catch(function () {});
    } else if (state.h !== dCache.hash) {
      const mergeScript =
        "(function(){\n" +
        "  try {\n" +
        "    var d = " + dCache.parsedJson + ";\n" +
        "    window.__ANTIGRAVITY_I18N_DATA__ = d;\n" +
        "    window.__ANTIGRAVITY_I18N_DATA_HASH__ = " + JSON.stringify(dCache.hash) + ";\n" +
        "    if (d && d.exact) window.__ANTIGRAVITY_EXACT__ = Object.assign(window.__ANTIGRAVITY_EXACT__ || {}, d.exact);\n" +
        "    if (d && d.reverse_map) window.__ANTIGRAVITY_REVERSE_MAP__ = Object.assign(window.__ANTIGRAVITY_REVERSE_MAP__ || {}, d.reverse_map);\n" +
        "    if (d && Array.isArray(d.regex_rules)) {\n" +
        "      var rr = [];\n" +
        "      for (var i = 0; i < d.regex_rules.length; i++) {\n" +
        "        try { rr.push({ re: new RegExp(d.regex_rules[i].pattern), rep: d.regex_rules[i].replacement }); } catch (e) {}\n" +
        "      }\n" +
        "      window.__ANTIGRAVITY_REGEX_RULES__ = rr;\n" +
        "    }\n" +
        "    if (d && Array.isArray(d.exemptions)) window.__ANTIGRAVITY_EXEMPTIONS__ = d.exemptions;\n" +
        "    window.__ANTIGRAVITY_EXACT_LOWER__ = null;\n" +
        "    window.__ANTIGRAVITY_PREFIX_ENTRIES__ = null;\n" +
        "    if (typeof window.__antigravity_translateWholePage === 'function') window.__antigravity_translateWholePage();\n" +
        "  } catch (e) {}\n" +
        "})();";
      await wc.executeJavaScript(mergeScript).catch(function () {});
    } else {
      wc.executeJavaScript(
        "if (typeof window.__antigravity_translateWholePage === 'function') window.__antigravity_translateWholePage();"
      ).catch(function () {});
    }

    wcInjectedDataHash.set(wc, dCache.hash);
  } catch (_) {}
}

// Translate native Electron menu labels safely
if (Menu && typeof Menu.buildFromTemplate === "function") {
  const origBuildFromTemplate = Menu.buildFromTemplate.bind(Menu);
  function translateTemplate(items) {
    if (!Array.isArray(items)) return items;
    const dCache = getCachedData();
    const exactMap = (dCache && dCache.exact) || {};
    return items.map(function (item) {
      if (!item) return item;
      const clone = Object.assign({}, item);
      if (typeof clone.label === "string") {
        const clean = clone.label.trim();
        const noAmp = clean.replace(/&/g, "").trim();
        if (exactMap[clean]) {
          clone.label = exactMap[clean];
        } else if (noAmp && exactMap[noAmp]) {
          clone.label = exactMap[noAmp];
        }
      }
      if (Array.isArray(clone.submenu)) {
        clone.submenu = translateTemplate(clone.submenu);
      }
      return clone;
    });
  }
  Menu.buildFromTemplate = function (template) {
    try {
      template = translateTemplate(template);
    } catch (_) {}
    return origBuildFromTemplate(template);
  };
}

// Full-lifecycle WebContents guard: covers initial load, reload (F5), child windows, and SPA routes
app.on("web-contents-created", function (_event, wc) {
  wc.on("dom-ready", function () {
    wcInjectedDataHash.delete(wc);
    ensureI18nInjected(wc, false);
  });
  wc.on("did-finish-load", function () {
    ensureI18nInjected(wc, true);
  });
  wc.on("did-navigate-in-page", function () {
    ensureI18nInjected(wc, true);
  });
});

require.main.filename = originalMain;
require(originalMain);
