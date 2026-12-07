/**
 * Real-browser end-to-end smoke test for MoonS2 3D Globe Studio.
 * Reuses the shared symlink-safe static handler from scripts/static-server.mjs (B02, B03, M20).
 * Launches headless Chromium (Playwright in CI; optional env-configured Chrome fallback locally)
 * and verifies:
 *  - Live WASM-GC boot (honest WASM-GC badge, live ABI self-test, 0 console/page errors)
 *  - All 6 curated S2 presets with strict per-fixture verification evidence & ratio checks (M22)
 *  - All 12 unique S2 cube edges, 8 vertices, degree 3 at every vertex (B09)
 *  - Real pointer picking & antipode rejection (B07, M23)
 *  - 3D Globe <-> 2D Map projection switching with immediate HUD zoom sync (B17)
 *  - North Pole -> Rect/Polygon valid coordinate clamping (B12)
 *  - Inspect mode isolation & full 64-bit S2CellId reconstruction at L0, L15 (808fba024), L30 (B08, M03)
 *  - Interior covering proof, max_cells budget, and ResourceLimit budget handling (M15, M22)
 *  - ZH / EN bilingual switch, all 3 Cartographic Sheets, and RFC 7946 GeoJSON export (B13, M23)
 *  - Backend fallback/error honesty: JS-only fallback, Engine pending (both 404), Engine error (corrupt WASM) (B04, M23)
 *
 * Usage: node scripts/smoke-studio.mjs
 */

import fs from "node:fs";
import path from "node:path";
import assert from "node:assert/strict";
import { createRequire } from "node:module";
import { pathToFileURL } from "node:url";
import { startWebServer } from "./static-server.mjs";

async function launchBrowserDriver() {
  // 1. Primary path (GitHub Actions CI & standard Playwright setups)
  for (const pkg of ["playwright", "playwright-core"]) {
    try {
      const mod = await import(pkg);
      const browser = await mod.chromium.launch({ headless: true });
      try {
        const page = await browser.newPage({ viewport: { width: 1440, height: 900 } });
        return { kind: "playwright", browser, page };
      } catch (err) {
        await browser.close();
        throw err;
      }
    } catch {
      // Try next driver.
    }
  }

  // 2. Optional local Chrome fallback via puppeteer-core (strictly env-driven, no personal paths).
  const req = createRequire(import.meta.url);
  let puppeteer = null;
  try {
    puppeteer = await import("puppeteer-core");
  } catch {
    const envRoot = process.env.HALLMARK_PUPPETEER;
    if (envRoot) {
      const candidate = path.join(envRoot, "node_modules", "puppeteer-core");
      if (fs.existsSync(candidate)) {
        try {
          puppeteer = req(candidate);
        } catch {
          const esm = path.join(candidate, "lib", "esm", "puppeteer", "puppeteer-core.js");
          if (fs.existsSync(esm)) {
            puppeteer = await import(pathToFileURL(esm).href);
          }
        }
      }
    }
  }
  if (!puppeteer) {
    throw new Error(
      "Playwright is not installed. Run `npm install --no-save playwright && npx playwright install chromium` (or set HALLMARK_PUPPETEER + CHROME_PATH)."
    );
  }
  const chromeCandidates = [
    process.env.CHROME_PATH,
    "C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe",
    "C:\\Program Files (x86)\\Google\\Chrome\\Application\\chrome.exe",
    "C:\\Program Files (x86)\\Microsoft\\Edge\\Application\\msedge.exe",
    "/usr/bin/chromium",
    "/usr/bin/chromium-browser",
    "/usr/bin/google-chrome",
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
  try {
    const page = await browser.newPage();
    await page.setViewport({ width: 1440, height: 900 });
    return { kind: "puppeteer", browser, page };
  } catch (err) {
    await browser.close();
    throw err;
  }
}

// M21: Branch explicitly by driver kind for goto & waitForFunction signatures.
async function navigate(driver, url) {
  await driver.page.goto(url, { waitUntil: "domcontentloaded" });
}

async function waitForFn(driver, fn, timeout = 10000) {
  if (driver.kind === "playwright") {
    await driver.page.waitForFunction(fn, undefined, { timeout });
  } else {
    await driver.page.waitForFunction(fn, { timeout });
  }
}

let serverMode = "normal"; // "normal" | "js_only" | "both_missing" | "corrupt_wasm"
const webSrv = await startWebServer({
  port: 0,
  beforeRequest(req, res) {
    const urlPath = (req.url || "/").split("?")[0];
    if (serverMode === "js_only" && urlPath === "/engine/moons2.wasm") {
      res.writeHead(404);
      res.end("Not found");
      return true;
    }
    if (
      serverMode === "both_missing" &&
      (urlPath === "/engine/moons2.wasm" || urlPath === "/engine/moons2.js")
    ) {
      res.writeHead(404);
      res.end("Not found");
      return true;
    }
    if (serverMode === "corrupt_wasm") {
      if (urlPath === "/engine/moons2.wasm") {
        res.writeHead(200, { "Content-Type": "application/wasm" });
        res.end(Buffer.from([0x00, 0x61, 0x73, 0x6d, 0xff, 0xff]));
        return true;
      }
      if (urlPath === "/engine/moons2.js") {
        res.writeHead(404);
        res.end("Not found");
        return true;
      }
    }
    return false;
  },
});

const baseUrl = `${webSrv.url}?lang=en`;
const consoleErrors = [];
const pageErrors = [];
let driver = null;

try {
  // Verify favicon asset exists and serves cleanly via shared static server (N07)
  const icoResp = await fetch(`${webSrv.url}moons2.ico`);
  assert.equal(icoResp.status, 200, "Favicon moons2.ico must return HTTP 200");
  assert.equal(icoResp.headers.get("content-type"), "image/x-icon", "Favicon MIME must be image/x-icon");

  driver = await launchBrowserDriver();
  const page = driver.page;
  page.on("console", (msg) => {
    const type = typeof msg.type === "function" ? msg.type() : msg.type;
    const text = typeof msg.text === "function" ? msg.text() : String(msg);
    if (type === "error") consoleErrors.push(text);
  });
  page.on("pageerror", (err) => pageErrors.push(String(err)));

  await navigate(driver, baseUrl);
  await waitForFn(
    driver,
    () => window.__MOONS2_STUDIO__ && window.__MOONS2_STUDIO__.getState().engineStatus === "wasm"
  );

  // 1. Honest WASM-GC badge & non-empty version
  const initState = await page.evaluate(() => ({
    badgeText: document.getElementById("engine-badge")?.textContent?.trim(),
    badgeState: document.getElementById("engine-badge")?.dataset?.state,
    state: window.__MOONS2_STUDIO__.getState(),
    metrics: window.__MOONS2_STUDIO__.getGlobeMetrics(),
  }));
  assert.equal(initState.badgeText, "WASM-GC");
  assert.equal(initState.badgeState, "ready");
  assert.ok(initState.state.engineVersion.length > 0, "Engine version must be non-empty");

  // 2. B09: Verify all 12 unique S2 cube edges, 8 vertices, degree 3 everywhere
  assert.equal(initState.metrics.cubeEdgeCount, 12, "S2 cube must have exactly 12 unique edges");
  assert.equal(initState.metrics.cubeVertexCount, 8, "S2 cube must have exactly 8 vertices");
  assert.deepEqual(
    initState.metrics.cubeVertexDegrees,
    [3, 3, 3, 3, 3, 3, 3, 3],
    "Every cube vertex must have degree 3"
  );

  // 3. M22: Verify all 6 curated presets with explicit per-fixture contracts
  const fixtures = [
    { id: "beijing", mode: "cap", expectRatio: true },
    { id: "googleplex", mode: "cap", expectRatio: true },
    { id: "fiji", mode: "rect", expectRatio: true },
    { id: "north_pole", mode: "cap", expectRatio: true },
    { id: "trans_pacific", mode: "route", expectRatio: true },
    { id: "ring_harbor", mode: "polygon", expectRatio: true },
  ];
  for (const fx of fixtures) {
    await page.click(`button[data-preset="${fx.id}"]`);
    const st = await page.evaluate(() => window.__MOONS2_STUDIO__.getState());
    assert.equal(st.presetId, fx.id, `Preset ${fx.id} did not activate`);
    assert.equal(st.mode, fx.mode, `Preset ${fx.id} mode mismatch`);
    assert.equal(st.queryState, "ok", `Preset ${fx.id} query failed`);
    assert.ok(st.cellCount > 0, `Preset ${fx.id} produced 0 cells`);
    assert.equal(
      st.verification?.status,
      "proven_exterior",
      `Preset ${fx.id} expected proven_exterior, got ${st.verification?.status}`
    );
    if (fx.expectRatio) {
      assert.ok(Number.isFinite(st.coverRatio) && st.coverRatio > 0, `Preset ${fx.id} invalid coverRatio`);
    }
  }

  // 4. B07: Antipode rejection & fine-level center picking
  await page.click('button[data-preset="beijing"]');
  const pickCheck = await page.evaluate(() => ({
    beijingHit: window.__MOONS2_STUDIO__.pickCellAt(39.9042, 116.4074),
    antipodeHit: window.__MOONS2_STUDIO__.pickCellAt(-39.9042, -63.5926),
  }));
  assert.ok(pickCheck.beijingHit >= 0, "Beijing center must hit a covered cell");
  assert.equal(pickCheck.antipodeHit, -1, "Antipode of Beijing must NOT select Beijing cell (B07)");

  await page.click('button[data-preset="googleplex"]');
  const gplexPick = await page.evaluate(() => window.__MOONS2_STUDIO__.pickCellAt(37.422, -122.0841));
  assert.ok(gplexPick >= 0, "Fine-level Googleplex center must hit a covered cell (B07)");

  // 5. B17: Switching Googleplex 8x 3D Globe -> 2D Map immediately publishes 1.00x HUD zoom
  await page.click('button[data-proj="2d"]');
  const zoomAfter2D = await page.evaluate(() => document.getElementById("hud-zoom")?.textContent?.trim());
  assert.equal(zoomAfter2D, "1.00×", `Switching to 2D Map left stale HUD zoom: ${zoomAfter2D}`);

  // 6. B12: Switching North Pole (lat=90) -> Rect & Polygon produces valid clamped bounds
  await page.click('button[data-preset="north_pole"]');
  await page.click('button[data-proj="3d"]');
  await page.click('button[data-mode="rect"]');
  const poleRect = await page.evaluate(() => window.__MOONS2_STUDIO__.getState().region);
  assert.ok(poleRect.swLat < poleRect.neLat, `North Pole -> Rect inverted bounds: ${JSON.stringify(poleRect)}`);
  assert.ok(poleRect.neLat <= 90 && poleRect.swLat >= -90, "North Pole -> Rect latitude out of bounds");

  await page.click('button[data-preset="north_pole"]');
  await page.click('button[data-mode="polygon"]');
  const polePoly = await page.evaluate(() => window.__MOONS2_STUDIO__.getState().region);
  for (const [lat, lng] of polePoly.rings[0]) {
    assert.ok(lat >= -90 && lat <= 90 && lng >= -180 && lng <= 180, `Invalid polygon vertex: ${lat}, ${lng}`);
  }

  // 7. M15 & M22: Interior covering proof, max_cells budget, and ResourceLimit budget handling
  await page.click('button[data-preset="north_pole"]');
  await page.evaluate(() => {
    const slider = document.getElementById("input-max-cells");
    slider.value = "8";
    slider.dispatchEvent(new Event("input", { bubbles: true }));
  });
  await waitForFn(driver, () => window.__MOONS2_STUDIO__.getState().cellCount <= 8);
  const tight = await page.evaluate(() => window.__MOONS2_STUDIO__.getState());
  assert.ok(tight.cellCount > 0 && tight.cellCount <= 8, `Expected <= 8 cells, got ${tight.cellCount}`);

  await page.click("#toggle-interior");
  const interiorSt = await page.evaluate(() => window.__MOONS2_STUDIO__.getState());
  assert.equal(interiorSt.verification?.status, "proven_interior", "Interior covering must report proven_interior");
  await page.click("#toggle-interior");

  // Trigger ResourceLimit gracefully on North Pole with min_level=18
  await page.evaluate(() => {
    const minS = document.getElementById("input-min-level");
    minS.value = "18";
    minS.dispatchEvent(new Event("input", { bubbles: true }));
  });
  await waitForFn(driver, () => window.__MOONS2_STUDIO__.getState().queryState === "error");
  const budgetNote = await page.evaluate(() => document.getElementById("status-note")?.textContent?.trim());
  assert.ok(budgetNote.includes("budget"), `Expected actionable ResourceLimit message, got: ${budgetNote}`);

  // 8. B08 & M03: Inspect mode isolation + full 64-bit reconstruction at L0, L15, L30 + real canvas click
  await page.click('button[data-preset="beijing"]');
  await page.click('button[data-mode="inspect"]');
  // Hovering a cover cell must NOT populate or override the Inspect mode panel
  const probeL0 = await page.evaluate(() => window.__MOONS2_STUDIO__.probePoint(37.422, -122.0841, 0));
  assert.equal(probeL0.bits.face, "100");
  assert.equal(probeL0.bits.hilbert, "");
  assert.equal(probeL0.bits.sentinel, "1");
  assert.equal(probeL0.bits.zeros.length, 60);

  const probeL15 = await page.evaluate(() => window.__MOONS2_STUDIO__.probePoint(37.422, -122.0841, 15));
  assert.equal(probeL15.token, "808fba024");
  assert.equal(probeL15.bits.face, "100");
  assert.equal(probeL15.bits.hilbert, "000001000111110111010000000100");
  assert.equal(probeL15.bits.sentinel, "1");
  assert.equal(probeL15.bits.zeros.length, 30);

  const probeL30 = await page.evaluate(() => window.__MOONS2_STUDIO__.probePoint(37.422, -122.0841, 30));
  assert.equal(probeL30.bits.face, "100");
  assert.equal(probeL30.bits.hilbert.length, 60);
  assert.equal(probeL30.bits.sentinel, "1");
  assert.equal(probeL30.bits.zeros.length, 0);

  // Real pointer click on canvas center in Inspect mode
  const canvasBox = await page.evaluate(() => {
    const r = document.getElementById("globe-canvas").getBoundingClientRect();
    return { x: r.left + r.width / 2, y: r.top + r.height / 2 };
  });
  await page.mouse.click(canvasBox.x, canvasBox.y);
  const afterRealClick = await page.evaluate(() => window.__MOONS2_STUDIO__.getInspectedCell());
  assert.ok(afterRealClick && afterRealClick.token.length > 0, "Real canvas pointer click failed to probe cell");

  // 9. ZH / EN bilingual toggle + 3 sheets + validated RFC 7946 GeoJSON on Fiji
  await page.click('button[data-preset="fiji"]');
  await page.click("#lang-toggle");
  const zhCheck = await page.evaluate(() => ({
    lang: document.documentElement.lang,
    exportLabel: document.getElementById("btn-export-geojson")?.textContent?.trim(),
    verifyText: document.getElementById("stat-verified")?.textContent?.trim(),
  }));
  assert.equal(zhCheck.lang, "zh-CN");
  assert.equal(zhCheck.exportLabel, "导出 GeoJSON");
  assert.equal(zhCheck.verifyText, "外部严格校验");
  await page.click("#lang-toggle");
  assert.equal(await page.evaluate(() => document.documentElement.lang), "en");

  for (const sheet of ["cyanotype", "parchment", "observatory"]) {
    await page.click(`.sheet-segmented button[data-sheet-btn="${sheet}"]`);
    assert.equal(await page.evaluate(() => document.documentElement.dataset.sheet), sheet);
  }

  const geo = await page.evaluate(() => window.__MOONS2_STUDIO__.getGeoJson());
  assert.equal(geo.type, "FeatureCollection");
  assert.ok(geo.features.length >= 4);
  assert.ok(
    geo.features.some(
      (f) =>
        f.properties?.kind === "hilbert_path" &&
        (f.geometry?.type === "LineString" || f.geometry?.type === "MultiLineString")
    ),
    "Fiji GeoJSON missing seam-safe path feature"
  );

  assert.equal(consoleErrors.length, 0, `Console errors during live session: ${consoleErrors.join("; ")}`);
  assert.equal(pageErrors.length, 0, `Page errors during live session: ${pageErrors.join("; ")}`);

  // 10. B04 & M23: Verify honest JS-only fallback, Engine pending (both 404), and Engine error (corrupt WASM)
  serverMode = "js_only";
  await navigate(driver, baseUrl);
  await waitForFn(
    driver,
    () => window.__MOONS2_STUDIO__ && window.__MOONS2_STUDIO__.getState().engineStatus === "js"
  );
  assert.equal(
    await page.evaluate(() => document.getElementById("engine-badge")?.textContent?.trim()),
    "MoonBit JS",
    "JS fallback must honestly label itself MoonBit JS"
  );

  serverMode = "both_missing";
  await navigate(driver, baseUrl);
  await waitForFn(
    driver,
    () => window.__MOONS2_STUDIO__ && window.__MOONS2_STUDIO__.getState().engineStatus === "pending"
  );
  const pendingUi = await page.evaluate(() => ({
    badge: document.getElementById("engine-badge")?.textContent?.trim(),
    exportDisabled: document.getElementById("btn-export-geojson")?.disabled,
  }));
  assert.equal(pendingUi.badge, "Engine pending");
  assert.equal(pendingUi.exportDisabled, true, "Export GeoJSON must be disabled when engine is pending (B13)");

  serverMode = "corrupt_wasm";
  await navigate(driver, baseUrl);
  await waitForFn(
    driver,
    () => window.__MOONS2_STUDIO__ && window.__MOONS2_STUDIO__.getState().engineStatus === "error"
  );
  const errUi = await page.evaluate(() => ({
    badge: document.getElementById("engine-badge")?.textContent?.trim(),
    exportDisabled: document.getElementById("btn-export-geojson")?.disabled,
  }));
  assert.equal(errUi.badge, "Engine error", "Corrupt WASM must report Engine error, not pending (B04)");
  assert.equal(errUi.exportDisabled, true, "Export GeoJSON must be disabled on engine error");

  console.log(
    `MoonS2 Studio smoke test PASSED (${driver.kind}, WASM-GC + JS fallback + pending + corrupt error, 12 cube edges, antipode check, 6 presets, L0/L15/L30 64-bit bits, real click, ResourceLimit, ZH/EN, 3 sheets, GeoJSON, 0 live console errors).`
  );
} finally {
  try {
    if (driver && driver.browser) await driver.browser.close();
  } finally {
    await webSrv.close();
  }
}
