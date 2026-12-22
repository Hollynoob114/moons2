/**
 * Real-browser end-to-end smoke test for MoonS2 3D Globe Studio.
 * Reuses the shared symlink-safe static handler from scripts/static-server.mjs (B02, B03, M20).
 * Launches headless Chromium (Playwright Chromium, CHROME_PATH or installed Chrome / Edge)
 * and verifies:
 *  - Live WASM-GC boot (honest WASM-GC badge, live ABI self-test, 0 console/page errors)
 *  - Shape index overlays, polygon hits and positive edge distances in both backends
 *  - All 6 curated S2 presets with strict per-fixture verification evidence & ratio checks (M22)
 *  - Fitted preset legibility in 3D (Googleplex 10 km & Beijing 80 km diameter >= 80 px) (#2)
 *  - Real 300px drag + release rotational inertia drift on 3D globe (#1)
 *  - All 12 unique S2 cube edges, 8 vertices, degree 3 at every vertex (B09)
 *  - Real pointer picking & antipode rejection (B07, M23)
 *  - 3D Globe <-> 2D Map projection switching, wrapped Fiji seam & North Pole zero-void framing (#3, B17)
 *  - North Pole -> Rect/Polygon valid coordinate clamping (B12)
 *  - Inspect mode isolation under real pointer hover + 64-bit S2CellId reconstruction at L0, L15, L30 (#15, B08, M03)
 *  - Custom geometry URL reload round-trip (#4) & idle paused 0-frame render check (#12)
 *  - Interior covering proof, max_cells budget, and ResourceLimit budget handling (M15, M22)
 *  - ZH / EN bilingual switch, all 3 Cartographic Sheets, and RFC 7946 GeoJSON export (s2_id_order_path, #14)
 *  - Backend fallback/error honesty & JS reconnect recovery after transient import failure (#16, B04, M23)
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
  const candidates = [
    process.env.CHROME_PATH,
    ...[process.env.PROGRAMFILES, process.env["PROGRAMFILES(X86)"], process.env.LOCALAPPDATA]
      .filter(Boolean)
      .flatMap((base) => [
        path.join(base, "Google", "Chrome", "Application", "chrome.exe"),
        path.join(base, "Microsoft", "Edge", "Application", "msedge.exe"),
      ]),
    "C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe",
    "C:\\Program Files (x86)\\Microsoft\\Edge\\Application\\msedge.exe",
    "/usr/bin/chromium", "/usr/bin/chromium-browser", "/usr/bin/google-chrome", "/usr/bin/microsoft-edge",
    "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
    "/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge",
  ];
  const chromeCandidates = [...new Set(candidates.filter((p) => p && fs.existsSync(p)))];
  const failures = [];
  for (const pkg of ["playwright", "playwright-core"]) {
    let chromium;
    try {
      ({ chromium } = await import(pkg));
    } catch (err) {
      failures.push(pkg + ": " + err.message.split("\n")[0]);
      continue;
    }
    // Prefer the pinned browser. A missing download must not prevent
    // Playwright itself from driving an installed Chrome or Edge.
    for (const executablePath of [undefined, ...chromeCandidates]) {
      let browser;
      try {
        browser = await chromium.launch({ headless: true, executablePath });
        const page = await browser.newPage({ viewport: { width: 1440, height: 900 } });
        console.log("Browser: " + (executablePath || "Playwright Chromium") + " " + browser.version());
        return { kind: "playwright", browser, page };
      } catch (err) {
        if (browser) await browser.close();
        failures.push((executablePath || pkg) + ": " + err.message.split("\n")[0]);
      }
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
      "No usable browser driver. Install Playwright and Chromium or set CHROME_PATH.\n" + failures.join("\n")
    );
  }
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

async function checkIndexDemo(page, label) {
  const before = await page.evaluate(() => {
    const studio = window.__MOONS2_STUDIO__;
    return [studio.getIndexDemo(), studio.getGlobeMetrics().indexDemoPathCount,
      document.getElementById("btn-index-demo").getAttribute("aria-pressed")];
  });
  assert.deepEqual(before, [null, 0, "false"], label + " retained a stale demo");
  await page.click("#btn-index-demo");
  const { note, result, paths, pressed } = await page.evaluate(() => {
    const studio = window.__MOONS2_STUDIO__;
    return {
      note: document.getElementById("status-note").textContent,
      result: studio.getIndexDemo(),
      paths: studio.getGlobeMetrics().indexDemoPathCount,
      pressed: document.getElementById("btn-index-demo").getAttribute("aria-pressed"),
    };
  });
  assert.match(note, /^Index demo/, label + " failed: " + note);
  assert.equal(pressed, "true");
  assert.equal(paths, 3);
  assert.equal(result.ok, true);
  assert.equal(result.shape_count, 4);
  assert.deepEqual(result.queries.map(q => q.type), ["contains_point", "intersects_polygon", "closest_edge"]);
  const [contains, intersection, closest] = result.queries;
  assert.deepEqual(contains.shape_ids, [2, 3]);
  assert.deepEqual(intersection.shape_ids, [0, 1, 2, 3]);
  const nearest = closest.results[0];
  assert.equal(nearest.shape_id, 1);
  assert.equal(nearest.edge_id, 0);
  assert.ok(Number.isFinite(nearest.distance_radians) && nearest.distance_radians > 0);
  assert.ok(note.includes((nearest.distance_radians * 6371.01).toFixed(2) + " km"), note);
  console.log(label, note);
}

async function sleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

function angularDeltaDeg(a, b) {
  let d = ((b - a + 540) % 360) - 180;
  return Math.abs(d);
}

let serverMode = "normal"; // "normal" | "js_only" | "js_flaky_once" | "both_missing" | "corrupt_wasm"
let jsFlakyFailed = false;
const webSrv = await startWebServer({
  port: 0,
  beforeRequest(req, res) {
    const urlPath = (req.url || "/").split("?")[0];
    if (serverMode === "js_only" && urlPath === "/engine/moons2.wasm") {
      res.writeHead(404);
      res.end("Not found");
      return true;
    }
    if (serverMode === "js_flaky_once") {
      if (urlPath === "/engine/moons2.wasm") {
        res.writeHead(404);
        res.end("Not found");
        return true;
      }
      if (urlPath === "/engine/moons2.js" && !jsFlakyFailed) {
        jsFlakyFailed = true;
        res.writeHead(500);
        res.end("Transient error");
        return true;
      }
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
    await checkIndexDemo(page, fx.id);
    assert.equal(st.presetId, fx.id, `Preset ${fx.id} did not activate`);
    assert.equal(st.mode, fx.mode, `Preset ${fx.id} mode mismatch`);
    assert.equal(st.queryState, "ok", `Preset ${fx.id} query failed`);
    assert.ok(st.cellCount > 0, `Preset ${fx.id} produced 0 cells`);
    assert.equal(
      st.verification?.status,
      "proven_exterior",
      `Preset ${fx.id} expected proven_exterior, got ${st.verification?.status}`
    );
    if (fx.id === "north_pole") {
      // A vertex at the pole must not turn this L3 cell into a hemisphere.
      const polarCell = await page.evaluate(() =>
        window.__MOONS2_STUDIO__.getGeoJson().features.find((f) => f.properties?.token === "5ac")
      );
      assert.equal(polarCell?.geometry?.type, "Polygon", "missing polar cell 5ac");
      const ring = polarCell.geometry.coordinates[0];
      assert.ok(ring.length >= 4 && ring.every(([lng, lat]) =>
        lng >= 90 - 1e-9 && lng <= 180 && lat >= 75 && lat <= 90
      ), "cell 5ac escaped the NE polar quadrant");
      assert.deepEqual(ring[0], ring.at(-1), "polar cell ring must close");
    }
    if (fx.expectRatio) {
      assert.ok(Number.isFinite(st.coverRatio) && st.coverRatio > 0, `Preset ${fx.id} invalid coverRatio`);
    }
  }

  // 4. B07 & #2: Antipode rejection, fine-level picking, and fitted 3D preset legibility (>= 80 px diameter)
  await page.click('button[data-preset="beijing"]');
  await sleep(580);
  const pickCheck = await page.evaluate(() => {
    const c = window.__MOONS2_STUDIO__.latLngToScreen(39.9042, 116.4074);
    const e = window.__MOONS2_STUDIO__.latLngToScreen(39.9042 + 80 / 111.32, 116.4074);
    const pxRadius = c && e ? Math.hypot(e[0] - c[0], e[1] - c[1]) : 0;
    return {
      beijingHit: window.__MOONS2_STUDIO__.pickCellAt(39.9042, 116.4074),
      antipodeHit: window.__MOONS2_STUDIO__.pickCellAt(-39.9042, -63.5926),
      pxRadius,
    };
  });
  assert.ok(pickCheck.beijingHit >= 0, "Beijing center must hit a covered cell");
  assert.equal(pickCheck.antipodeHit, -1, "Antipode of Beijing must NOT select Beijing cell (B07)");
  assert.ok(
    pickCheck.pxRadius >= 40,
    `Beijing 80 km cap must render >= 40 px radius (80 px diameter), got ${pickCheck.pxRadius.toFixed(1)} px (#2)`
  );

  await page.click('button[data-preset="googleplex"]');
  await sleep(580);
  const gplexCheck = await page.evaluate(() => {
    const c = window.__MOONS2_STUDIO__.latLngToScreen(37.422, -122.0841);
    const e = window.__MOONS2_STUDIO__.latLngToScreen(37.422 + 10 / 111.32, -122.0841);
    const pxRadius = c && e ? Math.hypot(e[0] - c[0], e[1] - c[1]) : 0;
    return {
      hit: window.__MOONS2_STUDIO__.pickCellAt(37.422, -122.0841),
      pxRadius,
    };
  });
  assert.ok(gplexCheck.hit >= 0, "Fine-level Googleplex center must hit a covered cell (B07)");
  assert.ok(
    gplexCheck.pxRadius >= 40,
    `Googleplex 10 km cap must render >= 40 px radius (80 px diameter), got ${gplexCheck.pxRadius.toFixed(1)} px (#2)`
  );

  // 5. B17 & #3: 3D -> 2D HUD zoom sync, plus wrapped Fiji seam & North Pole zero-void 2D framing
  await page.click('button[data-proj="2d"]');
  const zoomAfter2D = await page.evaluate(() => document.getElementById("hud-zoom")?.textContent?.trim());
  assert.equal(zoomAfter2D, "1.00×", `Switching to 2D Map left stale HUD zoom: ${zoomAfter2D}`);

  await page.click('button[data-preset="fiji"]');
  await sleep(80);
  await checkIndexDemo(page, "fiji 2D");
  await page.click("#btn-index-demo");
  assert.equal(await page.evaluate(() => window.__MOONS2_STUDIO__.getIndexDemo()), null);
  const fiji2D = await page.evaluate(() => {
    const canvas = document.getElementById("globe-canvas");
    const rect = canvas.getBoundingClientRect();
    const m = window.__MOONS2_STUDIO__.getGlobeMetrics();
    const west = window.__MOONS2_STUDIO__.latLngToScreen(-17.85, 177.5);
    const east = window.__MOONS2_STUDIO__.latLngToScreen(-17.85, -179.0);
    const ctx = canvas.getContext("2d");
    const sx = Math.max(0, Math.min(canvas.width - 1, Math.round((rect.width - 20) * m.dpr)));
    const sy = Math.max(0, Math.min(canvas.height - 1, Math.round((rect.height * 0.5) * m.dpr)));
    const rightPx = Array.from(ctx.getImageData(sx, sy, 1, 1).data);
    // Parse --globe-space color via tiny offscreen probe
    const probe = document.createElement("canvas");
    probe.width = 1;
    probe.height = 1;
    const pctx = probe.getContext("2d");
    pctx.fillStyle = getComputedStyle(document.documentElement).getPropertyValue("--globe-space").trim();
    pctx.fillRect(0, 0, 1, 1);
    const spacePx = Array.from(pctx.getImageData(0, 0, 1, 1).data);
    return {
      width: rect.width,
      height: rect.height,
      west,
      east,
      rightPx,
      spacePx,
      hudZoom: document.getElementById("hud-zoom")?.textContent?.trim(),
    };
  });
  assert.ok(
    fiji2D.west && fiji2D.west[0] >= fiji2D.width * 0.15 && fiji2D.west[0] <= fiji2D.width * 0.85,
    `Fiji 2D west shore should be framed centrally, got ${JSON.stringify(fiji2D.west)} / ${fiji2D.width}`
  );
  assert.ok(
    fiji2D.east && fiji2D.east[0] >= fiji2D.width * 0.15 && fiji2D.east[0] <= fiji2D.width * 0.85,
    `Fiji 2D east shore should be framed centrally across +/-180 seam, got ${JSON.stringify(fiji2D.east)} / ${fiji2D.width}`
  );
  const fijiRightDiff =
    Math.abs(fiji2D.rightPx[0] - fiji2D.spacePx[0]) +
    Math.abs(fiji2D.rightPx[1] - fiji2D.spacePx[1]) +
    Math.abs(fiji2D.rightPx[2] - fiji2D.spacePx[2]);
  assert.ok(
    fijiRightDiff > 3,
    `Fiji 2D right canvas edge rendered empty space void instead of wrapped ocean (right=${fiji2D.rightPx}, space=${fiji2D.spacePx})`
  );

  await page.click('button[data-preset="north_pole"]');
  await sleep(80);
  const pole2D = await page.evaluate(() => {
    const canvas = document.getElementById("globe-canvas");
    const rect = canvas.getBoundingClientRect();
    const presetRect = document.querySelector(".preset-bar").getBoundingClientRect();
    const presetBottomInCanvas = presetRect.bottom - rect.top;
    const pt90 = window.__MOONS2_STUDIO__.latLngToScreen(90, 20);
    const pt78 = window.__MOONS2_STUDIO__.latLngToScreen(78, 20);
    return {
      height: rect.height,
      presetBottomInCanvas,
      pt90,
      pt78,
      hudZoom: document.getElementById("hud-zoom")?.textContent?.trim(),
    };
  });
  assert.equal(
    pole2D.hudZoom,
    "1.00×",
    `North Pole 2D should fit to 1.00× (not trap at Fiji zoom), got ${pole2D.hudZoom}`
  );
  assert.ok(
    pole2D.pt90 && pole2D.pt90[1] >= pole2D.presetBottomInCanvas + 16,
    `North Pole 2D lat=90 (y=${pole2D.pt90?.[1]?.toFixed(1)}) must clear floating preset bar (bottom=${pole2D.presetBottomInCanvas.toFixed(1)})`
  );
  assert.ok(
    pole2D.pt78 && pole2D.pt78[1] < pole2D.height * 0.5,
    `North Pole 2D cap band should stay cleanly visible in upper canvas, got y=${pole2D.pt78?.[1]?.toFixed(1)}`
  );

  // 5b. #1: Real 300px drag + release rotational inertia drift on 3D globe
  await page.click('button[data-proj="3d"]');
  await page.click('button[data-preset="fiji"]');
  await sleep(580);
  const dragBox = await page.evaluate(() => {
    const r = document.getElementById("globe-canvas").getBoundingClientRect();
    return { startX: r.left + r.width * 0.35, endX: r.left + r.width * 0.35 + 300, y: r.top + r.height * 0.5 };
  });
  await page.mouse.move(dragBox.startX, dragBox.y);
  await page.mouse.down();
  for (let s = 1; s <= 6; s++) {
    const nx = dragBox.startX + ((dragBox.endX - dragBox.startX) * s) / 6;
    await page.mouse.move(nx, dragBox.y);
    await sleep(16);
  }
  await page.mouse.up();
  const lngAtRelease = await page.evaluate(() => window.__MOONS2_STUDIO__.getGlobeMetrics().cameraLng);
  await sleep(450);
  const lngAfterCoast = await page.evaluate(() => window.__MOONS2_STUDIO__.getGlobeMetrics().cameraLng);
  const inertiaDrift = angularDeltaDeg(lngAtRelease, lngAfterCoast);
  assert.ok(
    inertiaDrift > 1.0,
    `3D globe must preserve rotational inertia after 300px drag release; drifted only ${inertiaDrift.toFixed(2)} deg (#1)`
  );

  // 5c. #12: Paused idle render loop must perform 0 unnecessary redraws
  await page.click('button[data-preset="north_pole"]');
  await sleep(580);
  await page.click("#btn-pause-curve");
  await sleep(220);
  const renderBeforeIdle = await page.evaluate(() => window.__MOONS2_STUDIO__.getGlobeMetrics().renderCount);
  await sleep(360);
  const renderAfterIdle = await page.evaluate(() => window.__MOONS2_STUDIO__.getGlobeMetrics().renderCount);
  assert.equal(
    renderAfterIdle - renderBeforeIdle,
    0,
    `Idle paused canvas should draw 0 frames, drew ${renderAfterIdle - renderBeforeIdle} (#12)`
  );
  await page.click("#btn-pause-curve");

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

  // 8. B08, M03 & #15: Inspect mode isolation under real pointer hover + L0/L15/L30 64-bit bits + real canvas click
  await page.click('button[data-preset="beijing"]');
  await sleep(580);
  await page.click('button[data-mode="inspect"]');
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

  // Real pointer hover over a rendered Beijing covered cell must NOT override Inspect mode's probed Googleplex cell!
  const beijingPt = await page.evaluate(() => {
    const r = document.getElementById("globe-canvas").getBoundingClientRect();
    const p = window.__MOONS2_STUDIO__.latLngToScreen(39.9042, 116.4074);
    return p ? { x: r.left + p[0], y: r.top + p[1] } : null;
  });
  assert.ok(beijingPt, "Beijing center should be visible on screen for hover isolation check");
  await page.mouse.move(beijingPt.x, beijingPt.y);
  await sleep(80);
  const afterHover = await page.evaluate(() => ({
    inspectedToken: window.__MOONS2_STUDIO__.getInspectedCell()?.token,
    domToken: document.getElementById("inspector-token")?.textContent?.trim(),
  }));
  assert.equal(
    afterHover.inspectedToken,
    "808fba024",
    `Hovering Beijing cell in Inspect mode must not clobber probed Googleplex cell (got ${afterHover.inspectedToken})`
  );
  assert.equal(afterHover.domToken, "808fba024");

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
        f.properties?.kind === "s2_id_order_path" &&
        (f.geometry?.type === "LineString" || f.geometry?.type === "MultiLineString")
    ),
    "Fiji GeoJSON missing seam-safe s2_id_order_path feature (#14)"
  );

  // 9b. #4 & #43 P2-3: Custom geometry URL reload restoration (fitted zoom on 10 km cap + missing-rings polygon honesty)
  await navigate(driver, `${webSrv.url}?custom=1&mode=rect&swLat=10&swLng=100&neLat=20&neLng=115&lang=en`);
  await waitForFn(
    driver,
    () => window.__MOONS2_STUDIO__ && window.__MOONS2_STUDIO__.getState().engineStatus === "wasm"
  );
  const restoredCustom = await page.evaluate(() => window.__MOONS2_STUDIO__.getState());
  assert.equal(restoredCustom.isCustomGeometry, true, "Reloaded custom URL must restore custom state (#4)");
  assert.equal(restoredCustom.mode, "rect");
  assert.equal(restoredCustom.region.swLat, 10);
  assert.equal(restoredCustom.region.neLng, 115);
  assert.ok(restoredCustom.cellCount > 0, "Restored custom rect must produce non-empty covering");

  await navigate(driver, `${webSrv.url}?custom=1&mode=cap&lat=37.422&lng=-122.0841&radiusKm=10&lang=en`);
  await waitForFn(
    driver,
    () => window.__MOONS2_STUDIO__ && window.__MOONS2_STUDIO__.getState().engineStatus === "wasm"
  );
  await sleep(580);
  const customCapRadius = await page.evaluate(() => {
    const c = window.__MOONS2_STUDIO__.latLngToScreen(37.422, -122.0841);
    const e = window.__MOONS2_STUDIO__.latLngToScreen(37.422 + 10 / 111.32, -122.0841);
    return c && e ? Math.hypot(e[0] - c[0], e[1] - c[1]) : 0;
  });
  assert.ok(
    customCapRadius >= 40,
    `Restored 10 km custom cap must auto-fit camera zoom (>= 40 px radius), got ${customCapRadius.toFixed(1)} px`
  );

  await navigate(driver, `${webSrv.url}?custom=1&mode=polygon&lang=en`);
  await waitForFn(
    driver,
    () => window.__MOONS2_STUDIO__ && window.__MOONS2_STUDIO__.getState().engineStatus === "wasm"
  );
  const brokenPolyState = await page.evaluate(() => window.__MOONS2_STUDIO__.getState());
  assert.equal(
    brokenPolyState.isCustomGeometry,
    false,
    "Polygon URL without rings must fall back cleanly to preset instead of marking preset as custom"
  );

  // 9c. #43 P2-1: Direct load on zoomed-in presets (googleplex x3, beijing) must never throw IndexSizeError
  for (const preset of ["googleplex", "googleplex", "googleplex", "beijing"]) {
    await navigate(driver, `${webSrv.url}?preset=${preset}&lang=en`);
    await waitForFn(
      driver,
      () => window.__MOONS2_STUDIO__ && window.__MOONS2_STUDIO__.getState().engineStatus === "wasm"
    );
    await sleep(120);
  }

  assert.equal(consoleErrors.length, 0, `Console errors during live session: ${consoleErrors.join("; ")}`);
  assert.equal(pageErrors.length, 0, `Page errors during live session: ${pageErrors.join("; ")}`);

  // 10. B04, M23 & #16: Honest JS fallback, JS reconnect recovery after transient error, pending (404), corrupt WASM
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

  await checkIndexDemo(page, "JS fallback");

  // #16: Transient moons2.js import failure must recover when clicking Reconnect engine
  jsFlakyFailed = false;
  serverMode = "js_flaky_once";
  await navigate(driver, baseUrl);
  await waitForFn(
    driver,
    () => window.__MOONS2_STUDIO__ && window.__MOONS2_STUDIO__.getState().engineStatus === "error"
  );
  await page.click(".secondary-details summary");
  await page.click("#btn-reload-engine");
  await waitForFn(
    driver,
    () => window.__MOONS2_STUDIO__ && window.__MOONS2_STUDIO__.getState().engineStatus === "js"
  );
  assert.equal(
    await page.evaluate(() => document.getElementById("engine-badge")?.textContent?.trim()),
    "MoonBit JS",
    "Reconnect engine must recover from a cached failed ES module import (#16)"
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
    statCells: document.getElementById("stat-cells")?.textContent?.trim(),
    statRatio: document.getElementById("stat-ratio")?.textContent?.trim(),
  }));
  assert.equal(await page.evaluate(() => document.getElementById("btn-index-demo").disabled), true);
  assert.equal(pendingUi.badge, "Engine pending");
  assert.equal(pendingUi.exportDisabled, true, "Export GeoJSON must be disabled when engine is pending (B13)");
  assert.equal(pendingUi.statCells, "—", "Pending summary cells should display em-dash placeholder");
  assert.equal(pendingUi.statRatio, "—", "Pending summary ratio should display em-dash placeholder");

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
  assert.equal(await page.evaluate(() => document.getElementById("btn-index-demo").disabled), true);
  assert.equal(errUi.badge, "Engine error", "Corrupt WASM must report Engine error, not pending (B04)");
  assert.equal(errUi.exportDisabled, true, "Export GeoJSON must be disabled on engine error");

  assert.equal(pageErrors.length, 0, `Page errors during backend checks: ${pageErrors.join("; ")}`);
  console.log(
    `MoonS2 Studio smoke test PASSED (${driver.kind}, WASM-GC + JS fallback/reconnect + pending + corrupt error, 6 index demos, 12 cube edges, 300px inertia drift, >=80px preset legibility, 2D wrapped Fiji & zero-void North Pole, 0-frame paused idle, real hover isolation, custom URL reload, s2_id_order_path GeoJSON, 0 live console errors).`
  );
} finally {
  try {
    if (driver && driver.browser) await driver.browser.close();
  } finally {
    await webSrv.close();
  }
}
