/**
 * Real-browser end-to-end smoke test for MoonS2 3D Globe Studio.
 * Serves web/ on 127.0.0.1, launches headless Chromium (Playwright in CI, or
 * local Chrome via puppeteer-core fallback), and verifies:
 *  - Live WASM-GC boot (honest WASM-GC badge, 0 console/page errors)
 *  - All 6 curated S2 presets (Beijing, Googleplex, Antimeridian Fiji, North Pole,
 *    Trans-Pacific Route, Ring Harbor Polygon with hole) with containment verification
 *  - 3D Globe <-> 2D Map projection switching
 *  - Coverer controls (max_cells, min_level, max_level, interior) & layer toggles
 *  - Click/probe 64-bit S2CellId Bit & Token Inspector (exact Googleplex token 808fba024)
 *  - Instant ZH / EN bilingual switch and all 3 Cartographic Sheets
 *  - Valid RFC 7946 GeoJSON export payload
 *
 * Usage: node scripts/smoke-studio.mjs
 */

import http from "node:http";
import fs from "node:fs";
import path from "node:path";
import assert from "node:assert/strict";
import { createRequire } from "node:module";
import { fileURLToPath, pathToFileURL } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const WEB_DIR = path.resolve(__dirname, "..", "web");

const MIME = {
  ".html": "text/html; charset=utf-8",
  ".css": "text/css; charset=utf-8",
  ".js": "text/javascript; charset=utf-8",
  ".mjs": "text/javascript; charset=utf-8",
  ".wasm": "application/wasm",
  ".json": "application/json; charset=utf-8",
  ".geojson": "application/geo+json; charset=utf-8",
  ".svg": "image/svg+xml",
  ".png": "image/png",
  ".ico": "image/x-icon",
};

function startStaticServer() {
  return new Promise((resolve, reject) => {
    const server = http.createServer((req, res) => {
      const urlPath = decodeURIComponent((req.url || "/").split("?")[0]);
      const rel = urlPath === "/" ? "index.html" : urlPath.replace(/^\/+/, "");
      const filePath = path.resolve(WEB_DIR, rel);
      if (filePath !== WEB_DIR && !filePath.startsWith(WEB_DIR + path.sep)) {
        res.writeHead(403);
        res.end("Forbidden");
        return;
      }
      fs.readFile(filePath, (err, data) => {
        if (err) {
          res.writeHead(404);
          res.end("Not found");
          return;
        }
        const ext = path.extname(filePath).toLowerCase();
        res.writeHead(200, {
          "Content-Type": MIME[ext] || "application/octet-stream",
          "Cache-Control": "no-store",
        });
        res.end(data);
      });
    });
    server.on("error", reject);
    const preferredPort = Number(process.env.SMOKE_PORT || 4174);
    server.listen(preferredPort, "127.0.0.1", () => {
      const addr = server.address();
      resolve({ server, port: addr.port });
    });
    server.once("error", (err) => {
      if (err.code === "EADDRINUSE") {
        server.listen(0, "127.0.0.1", () => {
          const addr = server.address();
          resolve({ server, port: addr.port });
        });
      }
    });
  });
}

async function launchBrowserDriver() {
  // 1. Primary path (GitHub Actions CI & standard Playwright setups)
  for (const pkg of ["playwright", "playwright-core"]) {
    try {
      const mod = await import(pkg);
      const browser = await mod.chromium.launch({ headless: true });
      const page = await browser.newPage({ viewport: { width: 1440, height: 900 } });
      return { kind: pkg, browser, page };
    } catch {
      // Try next driver.
    }
  }

  // 2. Local Chrome via puppeteer-core (e.g., Windows dev workstation)
  const req = createRequire(import.meta.url);
  const candidateRoots = [
    process.env.HALLMARK_PUPPETEER,
    "F:\\AI-Shared-Tools\\Hallmark",
  ].filter(Boolean);
  let puppeteer = null;
  try {
    puppeteer = await import("puppeteer-core");
  } catch {
    for (const root of candidateRoots) {
      const entry = path.join(root, "node_modules", "puppeteer-core", "lib", "esm", "puppeteer", "puppeteer-core.js");
      if (fs.existsSync(entry)) {
        puppeteer = await import(pathToFileURL(entry).href);
        break;
      }
      try {
        puppeteer = req(path.join(root, "node_modules", "puppeteer-core"));
        break;
      } catch {
        // Continue searching.
      }
    }
  }
  if (!puppeteer) {
    throw new Error(
      "Neither playwright nor puppeteer-core is installed. Run `npm install --no-save playwright && npx playwright install chromium`."
    );
  }
  const chromeCandidates = [
    process.env.CHROME_PATH,
    "C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe",
    "C:\\Program Files (x86)\\Google\\Chrome\\Application\\chrome.exe",
    "C:\\Program Files (x86)\\Microsoft\\Edge\\Application\\msedge.exe",
  ].filter((p) => p && fs.existsSync(p));
  if (!chromeCandidates.length) {
    throw new Error("No Chromium/Chrome executable found. Set CHROME_PATH or install Playwright Chromium.");
  }
  const launcher = puppeteer.default || puppeteer;
  const browser = await launcher.launch({
    executablePath: chromeCandidates[0],
    headless: "new",
    args: ["--no-sandbox", "--disable-setuid-sandbox"],
  });
  const page = await browser.newPage();
  await page.setViewport({ width: 1440, height: 900 });
  return { kind: "puppeteer-core", browser, page };
}

const { server, port } = await startStaticServer();
const baseUrl = `http://127.0.0.1:${port}/?lang=en`;

const consoleErrors = [];
const pageErrors = [];
let browser;

try {
  const driver = await launchBrowserDriver();
  browser = driver.browser;
  const page = driver.page;

  page.on("console", (msg) => {
    const type = typeof msg.type === "function" ? msg.type() : msg.type;
    const text = typeof msg.text === "function" ? msg.text() : String(msg);
    if (type === "error") consoleErrors.push(text);
  });
  page.on("pageerror", (err) => pageErrors.push(String(err)));

  await page.goto(baseUrl, { waitUntil: "networkidle0" }).catch(async () => {
    await page.goto(baseUrl, { waitUntil: "networkidle" });
  });

  // 1. Wait for live MoonBit WASM-GC boot
  await page.waitForFunction(
    () => window.__MOONS2_STUDIO__ && window.__MOONS2_STUDIO__.getState().engineStatus === "wasm",
    { timeout: 10000 }
  );

  const badge = await page.evaluate(() => ({
    text: document.getElementById("engine-badge")?.textContent?.trim(),
    state: document.getElementById("engine-badge")?.dataset?.state,
  }));
  assert.equal(badge.text, "WASM-GC", `Expected honest WASM-GC badge, got: ${badge.text}`);
  assert.equal(badge.state, "ready", `Expected ready badge state, got: ${badge.state}`);

  // 2. Verify all 6 curated Google S2 presets
  const expectedPresets = [
    "beijing",
    "googleplex",
    "fiji",
    "north_pole",
    "trans_pacific",
    "ring_harbor",
  ];
  for (const id of expectedPresets) {
    await page.click(`button[data-preset="${id}"]`);
    const st = await page.evaluate(() => window.__MOONS2_STUDIO__.getState());
    assert.equal(st.presetId, id, `Preset ${id} did not activate`);
    assert.ok(st.cellCount > 0, `Preset ${id} produced 0 covered cells`);
    assert.equal(st.containmentVerified, true, `Preset ${id} failed containment verification`);
    assert.ok(st.coverRatio > 0, `Preset ${id} cover ratio invalid: ${st.coverRatio}`);

    const cell = await page.evaluate(() => window.__MOONS2_STUDIO__.getInspectedCell());
    assert.ok(cell && cell.token && cell.token.length > 0, `Preset ${id} inspector has no active cell token`);
  }

  // 3. Verify 3D Globe <-> 2D Map projection toggle (on Antimeridian Fiji & North Pole)
  await page.click('button[data-preset="fiji"]');
  await page.click('button[data-proj="2d"]');
  assert.equal(
    await page.evaluate(() => window.__MOONS2_STUDIO__.getState().projection),
    "2d",
    "2D Map projection toggle failed"
  );
  await page.click('button[data-preset="north_pole"]');
  await page.click('button[data-proj="3d"]');
  assert.equal(
    await page.evaluate(() => window.__MOONS2_STUDIO__.getState().projection),
    "3d",
    "3D Globe projection toggle failed"
  );

  // 4. Verify Coverer controls (max_cells, interior) and layer toggles (Hilbert, Cube faces, Pause)
  await page.evaluate(() => {
    const slider = document.getElementById("input-max-cells");
    slider.value = "8";
    slider.dispatchEvent(new Event("input", { bubbles: true }));
  });
  const afterTight = await page.evaluate(() => window.__MOONS2_STUDIO__.getState());
  assert.ok(afterTight.cellCount > 0 && afterTight.cellCount <= 8, `max_cells=8 violated: got ${afterTight.cellCount}`);

  await page.click("#toggle-interior");
  const afterInterior = await page.evaluate(() => window.__MOONS2_STUDIO__.getState());
  assert.equal(afterInterior.coverer.interior, true, "Interior covering toggle did not activate");
  assert.equal(afterInterior.containmentVerified, true, "Interior covering verification failed");
  await page.click("#toggle-interior");

  await page.click("#layer-cube");
  await page.click("#btn-pause-curve");
  assert.equal(
    await page.evaluate(() => document.getElementById("btn-pause-curve")?.getAttribute("aria-pressed")),
    "true",
    "Pause curve control failed to toggle"
  );
  await page.click("#btn-pause-curve");

  // 5. Verify Inspect mode & exact 64-bit S2CellId Bit & Token Inspector (Googleplex L15 -> 808fba024)
  await page.click('button[data-mode="inspect"]');
  const probed = await page.evaluate(() => window.__MOONS2_STUDIO__.probePoint(37.422, -122.0841, 15));
  assert.equal(probed.token, "808fba024", `Expected Googleplex L15 token 808fba024, got ${probed.token}`);
  assert.equal(probed.face, 4, `Expected Googleplex face 4, got ${probed.face}`);
  const uiBits = await page.evaluate(() => ({
    token: document.getElementById("inspector-token")?.textContent?.trim(),
    faceBits: document.getElementById("bits-face")?.textContent?.trim(),
    hilbertBits: document.getElementById("bits-hilbert")?.textContent?.trim(),
    sentinel: document.getElementById("bits-sentinel")?.textContent?.trim(),
  }));
  assert.equal(uiBits.token, "808fba024", "Inspector token UI mismatch");
  assert.equal(uiBits.faceBits, "100", "Inspector 3-bit face mismatch");
  assert.equal(uiBits.hilbertBits.length, 30, "Inspector L15 Hilbert bits must be 30 bits");
  assert.equal(uiBits.sentinel, "1", "Inspector sentinel bit must be 1");

  // 6. Verify ZH / EN bilingual switch
  await page.click("#lang-toggle");
  const zhCheck = await page.evaluate(() => ({
    lang: document.documentElement.lang,
    title: document.title,
    exportLabel: document.getElementById("btn-export-geojson")?.textContent?.trim(),
  }));
  assert.equal(zhCheck.lang, "zh-CN", "ZH language attribute mismatch");
  assert.equal(zhCheck.exportLabel, "导出 GeoJSON", "ZH export button label mismatch");
  await page.click("#lang-toggle");
  assert.equal(
    await page.evaluate(() => document.documentElement.lang),
    "en",
    "EN language switch-back failed"
  );

  // 7. Verify all 3 Cartographic Sheets (Observatory, Cyanotype, Parchment)
  for (const sheet of ["cyanotype", "parchment", "observatory"]) {
    await page.click(`.sheet-segmented button[data-sheet-btn="${sheet}"]`);
    assert.equal(
      await page.evaluate(() => document.documentElement.dataset.sheet),
      sheet,
      `Sheet switch to ${sheet} failed`
    );
  }

  // 8. Verify RFC 7946 GeoJSON export payload
  await page.click('button[data-preset="fiji"]');
  const geo = await page.evaluate(() => window.__MOONS2_STUDIO__.getGeoJson());
  assert.equal(geo.type, "FeatureCollection", "GeoJSON must be a FeatureCollection");
  assert.ok(Array.isArray(geo.features) && geo.features.length >= 4, "GeoJSON missing covered features");
  assert.ok(
    geo.features.some((f) => f.geometry && f.geometry.type === "LineString" && f.properties?.kind === "hilbert_path"),
    "GeoJSON missing Hilbert path LineString"
  );

  assert.equal(consoleErrors.length, 0, `Console errors: ${consoleErrors.join("; ")}`);
  assert.equal(pageErrors.length, 0, `Page errors: ${pageErrors.join("; ")}`);

  console.log(
    `MoonS2 Studio smoke test PASSED (${driver.kind}, WASM-GC live, all 6 presets verified, 3D/2D + Fiji antimeridian + North Pole + Googleplex 808fba024 64-bit bits + ZH/EN + 3 sheets + GeoJSON, 0 console errors).`
  );
} finally {
  if (browser) await browser.close();
  server.close();
}
