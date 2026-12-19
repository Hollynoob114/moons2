/**
 * Comprehensive real-browser end-to-end verification for MoonS2 Web Suite:
 *  - home.html (live WASM-GC preview globe, scene toggles, bilingual, sheets)
 *  - benchmarks.html (357+72 CSV integrity, break-even math parity with docs/M2.5.md,
 *    no-finite-breakeven guard, dynamic valid filter combos, missing-CSV error honesty)
 *  - index-lab.html (Guangzhou adaptive vs fixed parity, Pacific corridor covering,
 *    Holed geofence hole-exclusion proof, BVH 256-pt live parity & walkthrough steps)
 *  - Responsive zero-horizontal-overflow audit across all 7 required viewports:
 *    1920x1080, 1440x900, 1366x768, 1280x720, 1024x768, 390x844, 360x800
 *
 * Usage: node scripts/test-web-suite.mjs
 */

import fs from "node:fs";
import path from "node:path";
import crypto from "node:crypto";
import assert from "node:assert/strict";
import { startWebServer } from "./static-server.mjs";

async function launchBrowser() {
  const { chromium } = await import("playwright");
  const candidates = [
    process.env.CHROME_PATH,
    "C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe",
    "C:\\Program Files (x86)\\Microsoft\\Edge\\Application\\msedge.exe",
    "/usr/bin/chromium",
    "/usr/bin/google-chrome",
  ].filter((p) => p && fs.existsSync(p));
  for (const executablePath of [undefined, ...candidates]) {
    try {
      const browser = await chromium.launch({ headless: true, executablePath });
      return browser;
    } catch {
      // try next
    }
  }
  throw new Error("No Chromium/Chrome browser available for Playwright");
}

// 1. Verify read-only CSV copies in web/data/ match docs/ byte-for-byte
for (const name of ["m25-index.csv", "m25-small.csv"]) {
  const docHash = crypto.createHash("sha256").update(fs.readFileSync(path.join("docs", name))).digest("hex");
  const webHash = crypto.createHash("sha256").update(fs.readFileSync(path.join("web", "data", name))).digest("hex");
  assert.equal(webHash, docHash, `web/data/${name} SHA-256 drifted from docs/${name}`);
}

let breakCsv = false;
const srv = await startWebServer({
  port: 0,
  beforeRequest(req, res) {
    if (breakCsv && (req.url || "").startsWith("/data/m25-index.csv")) {
      res.writeHead(404);
      res.end("Not Found");
      return true;
    }
    return false;
  },
});

const browser = await launchBrowser();
const consoleErrors = [];
const pageErrors = [];

try {
  const page = await browser.newPage({ viewport: { width: 1440, height: 900 } });
  page.on("console", (m) => {
    if (m.type() === "error") consoleErrors.push(m.text());
  });
  page.on("pageerror", (e) => pageErrors.push(String(e)));

  // 2. Test Brand Overview (home.html)
  await page.goto(`${srv.url}home.html?lang=en`, { waitUntil: "domcontentloaded" });
  await page.waitForFunction(() => document.getElementById("home-engine-badge")?.dataset?.state === "ready", undefined, { timeout: 10000 });
  const homeBadge = await page.textContent("#home-engine-badge");
  assert.ok(homeBadge === "WASM-GC" || homeBadge === "MoonBit JS", `Unexpected home badge: ${homeBadge}`);
  for (const sc of ["north_pole", "fiji", "ring_harbor", "trans_pacific"]) {
    await page.click(`button[data-hero-scene="${sc}"]`);
    const readout = await page.textContent("#hero-readout");
    assert.match(readout, /\d+ cells/, `Home scene ${sc} failed to render live cells: ${readout}`);
  }
  await page.click("#lang-toggle");
  assert.equal(await page.evaluate(() => document.documentElement.lang), "zh-CN");
  await page.click("#lang-toggle");

  // 3. Test Benchmark Explorer (benchmarks.html)
  await page.goto(`${srv.url}benchmarks.html?lang=en`, { waitUntil: "domcontentloaded" });
  await page.waitForFunction(() => window.__MOONS2_BENCH__?.getRowCount() === 357, undefined, { timeout: 10000 });
  assert.equal(await page.evaluate(() => window.__MOONS2_BENCH__.getSmallRowCount()), 72);

  // Verify exact break-even numbers match docs/M2.5.md for local 5,000 points across all 3 targets
  const expectedBreakEven = { "wasm-gc": "521×", js: "914×", native: "2,076×" };
  for (const [target, exp] of Object.entries(expectedBreakEven)) {
    await page.evaluate((t) => window.__MOONS2_BENCH__.setScenario({ target: t, kind: "point", distribution: "local", shapes: 5000 }), target);
    const kpis = await page.$$eval(".kpi-value", (els) => els.map((e) => e.textContent.trim()));
    assert.equal(kpis[3], exp, `Break-even mismatch for ${target} local 5000 pts: got ${kpis[3]}, expected ${exp}`);
  }

  // Verify honest "No finite break-even" when scan is faster (100 local points) & zero NaN/Infinity
  await page.evaluate(() => window.__MOONS2_BENCH__.setScenario({ target: "wasm-gc", kind: "point", distribution: "local", shapes: 100 }));
  const smallKpiText = await page.textContent("#kpi-strip");
  assert.ok(smallKpiText.includes("No finite break-even"), `Expected no-finite-breakeven on 100 local pts, got: ${smallKpiText}`);
  assert.ok(!/NaN|Infinity/.test(smallKpiText), `Illegal NaN/Infinity in KPI strip: ${smallKpiText}`);

  // Verify dynamic reuse N input updates amortized cost without NaN (including N > 50,000 axis expansion)
  await page.fill("#input-reuse-n", "200000");
  await page.dispatchEvent("#input-reuse-n", "input");
  const afterReuse = await page.textContent("#kpi-strip");
  assert.ok(afterReuse.includes("N=200,000"), "Reuse N=200000 did not update KPI");
  assert.ok(!/NaN|Infinity/.test(afterReuse), "NaN/Infinity after reuse change");
  const amortLabels = await page.textContent("#chart-amort");
  assert.ok(amortLabels.includes("N=1M") || amortLabels.includes("N=100k"), "Amortized chart X-axis did not expand for N=200,000");

  // Verify single-scale cross-target chart renders Y-axis ticks and includes chord baseline
  await page.evaluate(() => window.__MOONS2_BENCH__.setScenario({ target: "wasm-gc", kind: "point", distribution: "identical", shapes: 5000 }));
  const crossLegend = await page.textContent("#chart-scale");
  assert.ok(crossLegend.includes("Chord² Scan"), "Cross-target chart missing chord baseline on identical 5000 pts");

  // Verify language toggle persists across reload via URL sync
  await page.click("#lang-toggle");
  assert.equal(await page.evaluate(() => document.documentElement.lang), "zh-CN");
  await page.reload({ waitUntil: "domcontentloaded" });
  await page.waitForFunction(() => window.__MOONS2_BENCH__?.getRowCount() === 357, undefined, { timeout: 10000 });
  assert.equal(await page.evaluate(() => document.documentElement.lang), "zh-CN", "Language did not persist across reload");
  await page.click("#lang-toggle");

  // Verify all 357 rows toggle
  await page.click("#toggle-all-rows");
  const rowCount = await page.$$eval("#main-tbody tr", (trs) => trs.length);
  assert.equal(rowCount, 357, `Expected 357 table rows, got ${rowCount}`);

  // 4. Test Index Lab & 3 Real Business Scenarios (index-lab.html)
  await page.goto(`${srv.url}index-lab.html?lang=en&scene=guangzhou`, { waitUntil: "domcontentloaded" });
  await page.waitForFunction(() => window.__MOONS2_LAB__?.getState().engineStatus === "wasm", undefined, { timeout: 10000 });
  const probeRoute = () => page.evaluate(async () => {
    const { MoonS2Client } = await import("./shared/engine-client.js");
    const client = new MoonS2Client();
    await client.init();
    const result = client.polylineQuery({
      coordinates: [[174,0],[179,0],[-179,0],[-174,0]], point: [180,1], interpolate: 0.5,
      clip_polygon: [
        [[176,-4],[-176,-4],[-176,4],[176,4],[176,-4]],
        [[179,-1],[-179,-1],[-179,1],[179,1],[179,-1]],
      ],
    });
    return { status: client.status, result };
  });
  const wasmUrl = "**/engine/moons2.wasm";
  for (const backend of ["wasm", "js"]) {
    // A truncated WASM module triggers fallback without a browser HTTP error.
    if (backend === "js") await page.route(wasmUrl, route => route.fulfill({
      contentType: "application/wasm", body: Buffer.from([0, 97, 115, 109]),
    }));
    const { status, result } = await probeRoute();
    assert.equal(status, backend);
    assert.equal(result.ok, true);
    assert.equal(result.clips.length, 2);
    assert.ok(Math.abs(result.nearest.t_line - 0.5) < 1e-12);
    assert.ok(Math.abs(Math.abs(result.interpolated[0]) - 180) < 1e-10);
    assert.ok(Math.abs(result.clips[1].t_end - 5 / 6) < 1e-12);
    if (backend === "js") await page.unroute(wasmUrl);
  }
  console.log("Antimeridian route with a hole verified in WASM-GC and JS");
  const gzParity = await page.textContent("#gz-parity");
  assert.ok(gzParity.includes("Exact parity"), `Guangzhou parity failed: ${gzParity}`);

  await page.click('button[data-scene-tab="pacific"]');
  const pacFoot = await page.textContent("#pac-foot");
  assert.match(pacFoot, /\d+ cells/, `Pacific corridor failed: ${pacFoot}`);

  await page.click('button[data-scene-tab="geofence"]');
  const holeVerdict = await page.textContent("#geo-verdict");
  assert.ok(holeVerdict.includes("EXCLUDED inside interior hole"), `Default hole probe failed: ${holeVerdict}`);
  assert.ok(holeVerdict.includes("(hole ring)"), `Hole probe nearest ring attribution failed: ${holeVerdict}`);
  await page.click('button[data-geo-probe="inside"]');
  const inVerdict = await page.textContent("#geo-verdict");
  assert.ok(inVerdict.includes("INSIDE geofence"), `Inside probe failed: ${inVerdict}`);
  assert.ok(inVerdict.includes("(outer shell)"), `Inside shell probe misattributed nearest ring: ${inVerdict}`);
  await page.click('button[data-geo-probe="outside"]');
  const outVerdict = await page.textContent("#geo-verdict");
  assert.ok(outVerdict.includes("OUTSIDE geofence"), `Outside probe failed: ${outVerdict}`);
  assert.ok(outVerdict.includes("(outer shell)"), `Outside probe misattributed nearest ring: ${outVerdict}`);

  await page.click('button[data-scene-tab="bvh"]');
  const bvhLive = await page.textContent("#bvh-live-box");
  assert.ok(bvhLive.includes("exact parity"), `BVH 256-pt parity failed: ${bvhLive}`);
  // Change one fixed-index hit so the two queries disagree despite both succeeding.
  const mismatch = await page.evaluate(async () => {
    const { MoonS2Client } = await import("./shared/engine-client.js");
    const original = MoonS2Client.prototype.shapeQuery;
    MoonS2Client.prototype.shapeQuery = function (request) {
      const response = original.call(this, request);
      if (request.adaptive === false) response.queries[0].results[0].shape_id = -1;
      return response;
    };
    try {
      document.querySelector('[data-bvh-dist="local"]').click();
      const box = document.getElementById("bvh-live-box");
      const en = box.querySelector(".parity-err")?.textContent;
      document.getElementById("lang-toggle").click();
      const zh = box.querySelector(".parity-err")?.textContent;
      return { en, zh };
    } finally {
      MoonS2Client.prototype.shapeQuery = original;
      if (document.documentElement.lang === "zh-CN") document.getElementById("lang-toggle").click();
    }
  });
  assert.match(mismatch.en, /mismatch/i);
  assert.match(mismatch.zh, /不一致/);
  assert.doesNotMatch(mismatch.en + mismatch.zh, /✓|exact parity/i);
  // Verify BVH archive card dynamically matches CSV (global 5000 pts: fixed12=9.754 us, build=7.776 ms)
  await page.click('button[data-bvh-dist="global"]');
  const globalArchive = await page.textContent("#bvh-archive-box");
  assert.ok(globalArchive.includes("9.754") && globalArchive.includes("7.776"), `BVH global archive mismatch with CSV: ${globalArchive}`);
  await page.click("#bvh-reset");
  assert.match(await page.textContent("#bvh-step-counter"), /^Step 0 \//);
  await page.click("#bvh-step");
  assert.match(await page.textContent("#bvh-step-counter"), /^Step 1 \//);

  assert.equal(consoleErrors.length, 0, `Console errors: ${consoleErrors.join("; ")}`);
  assert.equal(pageErrors.length, 0, `Page errors: ${pageErrors.join("; ")}`);

  // 5. Missing CSV error honesty test (separate check after clean error assertion)
  breakCsv = true;
  await page.goto(`${srv.url}benchmarks.html?lang=en`, { waitUntil: "domcontentloaded" });
  await page.waitForFunction(() => !document.getElementById("bench-error")?.hidden, undefined, { timeout: 5000 });
  const errMsg = await page.textContent("#bench-error");
  assert.ok(errMsg.includes("Failed to load"), `Expected honest CSV load error, got: ${errMsg}`);
  breakCsv = false;

  // 6. Responsive horizontal-overflow audit across all 7 required viewports & all 4 pages
  const viewports = [
    [1920, 1080],
    [1440, 900],
    [1366, 768],
    [1280, 720],
    [1024, 768],
    [390, 844],
    [360, 800],
  ];
  const pages = [
    "?lang=zh",
    "home.html?lang=zh",
    "benchmarks.html?lang=zh",
    "index-lab.html?lang=zh&scene=bvh",
  ];

  for (const [width, height] of viewports) {
    await page.setViewportSize({ width, height });
    for (const rel of pages) {
      await page.goto(`${srv.url}${rel}`, { waitUntil: "domcontentloaded" });
      await page.waitForTimeout(180);
      const overflow = await page.evaluate(() => {
        const doc = document.documentElement;
        return {
          scrollW: doc.scrollWidth,
          clientW: doc.clientWidth,
          diff: doc.scrollWidth - doc.clientWidth,
        };
      });
      assert.ok(
        overflow.diff <= 1,
        `Horizontal overflow on ${rel} @ ${width}x${height}: scrollWidth=${overflow.scrollW}, clientWidth=${overflow.clientW}`
      );
    }
  }

  console.log(
    "MoonS2 Web Suite E2E PASSED (CSV SHA-256 parity, Home live globe, Benchmarks 357+72 + exact break-even math + missing-CSV honesty, Index Lab 4 modules, 0 overflow across 7 viewports x 4 pages, 0 console/page errors)."
  );
} finally {
  await browser.close();
  await srv.close();
}
