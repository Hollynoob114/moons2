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
  const heroSpecsText = await page.textContent(".hero-specs");
  const wasmBytes = fs.statSync(path.join("web", "engine", "moons2.wasm")).size;
  const wasmKiB = (wasmBytes / 1024).toFixed(1) + " KiB";
  assert.ok(heroSpecsText.includes(wasmKiB), "Home must report the actual engine size: " + wasmKiB);
  assert.ok(heroSpecsText.includes("336.3 KiB"), `Expected updated WASM-GC size 336.3 KiB in home specs, got: ${heroSpecsText}`);
  assert.ok(heroSpecsText.includes("136 / 136 × 4"), `Expected updated 136 / 136 × 4 test count in home specs, got: ${heroSpecsText}`);
  const installCommand = "moon add Hollynoob114/moons2@0.1.2";
  const moduleVersion = fs.readFileSync("moon.mod", "utf8").match(/^version\s*=\s*"([^"]+)"/m)?.[1];
  assert.equal(installCommand, `moon add Hollynoob114/moons2@${moduleVersion}`, "Home install version must match moon.mod");
  const releaseNote = page.locator('[data-i18n="dev.status"]');
  assert.ok((await releaseNote.innerText()).includes(installCommand), "English install command must match the published module");
  const scenarioCardCount = await page.$$eval(".scenarios-grid .scenario-card", (els) => els.length);
  assert.equal(scenarioCardCount, 6, `Expected 6 interactive example cards on home.html, got ${scenarioCardCount}`);
  for (const sc of ["north_pole", "fiji", "ring_harbor", "trans_pacific"]) {
    await page.click(`button[data-hero-scene="${sc}"]`);
    const readout = await page.textContent("#hero-readout");
    assert.match(readout, /\d+ cells/, `Home scene ${sc} failed to render live cells: ${readout}`);
  }
  await page.click("#lang-toggle");
  assert.equal(await page.evaluate(() => document.documentElement.lang), "zh-CN");
  assert.ok((await releaseNote.innerText()).includes(installCommand), "Chinese install command must match the published module");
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
  assert.ok(/nodes|edges/i.test(gzParity), `Guangzhou live stats missing from parity box: ${gzParity}`);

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
  const traceAdap256 = await page.evaluate(() => window.__MOONS2_LAB__.getTraceSummary());
  assert.equal(traceAdap256?.mode, "tree", `Expected live adaptive BVH mode="tree" for 256 local pts, got ${JSON.stringify(traceAdap256)}`);
  assert.ok(traceAdap256.nodeCount > 1 && traceAdap256.eventCount > 0, `Expected real BVH nodes & trace events: ${JSON.stringify(traceAdap256)}`);
  assert.ok(traceAdap256.stats?.nodes_visited > 0 && traceAdap256.stats?.edges_tested > 0, `Expected live stats counters: ${JSON.stringify(traceAdap256)}`);

  // Verify 32-point fallback_scan mode from real engine
  await page.click('button[data-bvh-count="32"]');
  const traceScan32 = await page.evaluate(() => window.__MOONS2_LAB__.getTraceSummary());
  assert.equal(traceScan32?.mode, "scan", `Expected fallback_scan mode="scan" for 32 local pts, got ${JSON.stringify(traceScan32)}`);
  assert.ok(traceScan32.eventCount > 0, `Expected scan trace events for 32 pts: ${JSON.stringify(traceScan32)}`);

  // Restore 256 pts and verify Fixed L12 real priority-queue trace
  await page.click('button[data-bvh-count="256"]');
  await page.click('button[data-bvh-path="fixed"]');
  const traceFixed256 = await page.evaluate(() => window.__MOONS2_LAB__.getTraceSummary());
  assert.equal(traceFixed256?.mode, "fixed", `Expected fixed L12 trace mode="fixed", got ${JSON.stringify(traceFixed256)}`);
  assert.ok(traceFixed256.eventCount > 0, `Expected fixed trace events: ${JSON.stringify(traceFixed256)}`);
  await page.click('button[data-bvh-path="adaptive"]');

  // Change one fixed-index hit (shape_id and edge_id separately) so the two queries disagree despite both succeeding.
  const mismatch = await page.evaluate(async () => {
    const { MoonS2Client } = await import("./shared/engine-client.js");
    const original = MoonS2Client.prototype.shapeQuery;
    let mode = "shape";
    MoonS2Client.prototype.shapeQuery = function (request) {
      const response = original.call(this, request);
      if (request.adaptive === false && response.ok) {
        if (mode === "shape") response.queries[0].results[0].shape_id = -1;
        else if (mode === "edge") response.queries[0].results[0].edge_id = 999;
      }
      return response;
    };
    try {
      document.querySelector('[data-bvh-dist="local"]').click();
      const box = document.getElementById("bvh-live-box");
      const en = box.querySelector(".parity-err")?.textContent;
      document.getElementById("lang-toggle").click();
      const zh = box.querySelector(".parity-err")?.textContent;
      document.getElementById("lang-toggle").click();

      mode = "edge";
      document.querySelector('[data-bvh-dist="local"]').click();
      const edgeErr = box.querySelector(".parity-err")?.textContent;
      return { en, zh, edgeErr };
    } finally {
      MoonS2Client.prototype.shapeQuery = original;
      if (document.documentElement.lang === "zh-CN") document.getElementById("lang-toggle").click();
    }
  });
  assert.match(mismatch.en, /mismatch/i);
  assert.match(mismatch.zh, /不一致/);
  assert.match(mismatch.edgeErr, /mismatch/i);
  assert.doesNotMatch(mismatch.en + mismatch.zh, /✓|exact parity/i);

  // Verify M4-B collapsed-node & truncated-event separate budget pills + query-failure clears stale timeline/badge
  const traceEdgeCases = await page.evaluate(async () => {
    const { MoonS2Client } = await import("./shared/engine-client.js");
    const original = MoonS2Client.prototype.shapeQuery;
    let scenario = "partial";
    MoonS2Client.prototype.shapeQuery = function (request) {
      if (scenario === "fail") {
        return { ok: false, error: "<img onerror=alert(1)> injected failure" };
      }
      const response = original.call(this, request);
      if (scenario === "partial" && request.include_trace && response.ok && response.queries[0]?.trace) {
        const tr = response.queries[0].trace;
        tr.nodes_complete = false;
        tr.node_count = 999;
        tr.truncated = true;
        if (tr.nodes && tr.nodes[0]) tr.nodes[0].collapsed = true;
      }
      return response;
    };
    try {
      document.querySelector('[data-bvh-dist="local"]').click();
      const warnPills = Array.from(document.querySelectorAll("#bvh-trace-warnings .trace-warn-pill")).map((e) => e.textContent);
      scenario = "fail";
      document.querySelector('[data-bvh-dist="local"]').click();
      const failStep = document.getElementById("bvh-step-counter").textContent;
      const failTimelineCount = document.querySelectorAll("#bvh-timeline li").length;
      const failBadge = document.getElementById("bvh-trace-badge").textContent;
      const failHasRawImg = document.getElementById("bvh-live-box").querySelector("img") !== null;
      return { warnPills, failStep, failTimelineCount, failBadge, failHasRawImg };
    } finally {
      MoonS2Client.prototype.shapeQuery = original;
      document.querySelector('[data-bvh-dist="local"]').click();
    }
  });
  assert.equal(traceEdgeCases.warnPills.length, 2, `Expected 2 separate trace warning pills, got: ${JSON.stringify(traceEdgeCases.warnPills)}`);
  assert.equal(traceEdgeCases.failStep, "Step 0 / 0", `Failed BVH query left stale step counter: ${traceEdgeCases.failStep}`);
  assert.equal(traceEdgeCases.failTimelineCount, 0, "Failed BVH query left stale timeline items");
  assert.equal(traceEdgeCases.failBadge, "Error", `Expected Error badge on failed BVH query, got: ${traceEdgeCases.failBadge}`);
  assert.equal(traceEdgeCases.failHasRawImg, false, "XSS vulnerability: unescaped HTML rendered in #bvh-live-box");

  // Verify BVH archive card dynamically matches CSV (global 5000 pts: fixed12=9.754 us, build=7.776 ms)
  await page.click('button[data-bvh-dist="global"]');
  const globalArchive = await page.textContent("#bvh-archive-box");
  assert.ok(globalArchive.includes("9.754") && globalArchive.includes("7.776"), `BVH global archive mismatch with CSV: ${globalArchive}`);

  // Reproduce the README's live 256-point search independently of the archived timings.
  const globalTrace = await page.evaluate(() => window.__MOONS2_LAB__.getTraceSummary());
  assert.equal(globalTrace.truncated, false);
  assert.equal(globalTrace.eventCount, 22);
  assert.equal(globalTrace.stats.nodes_visited, 4);
  assert.equal(globalTrace.stats.edges_tested, 11);
  assert.equal(globalTrace.stats.subtrees_pruned, 3);
  assert.match(await page.textContent("#bvh-live-box"), /exact parity[\s\S]*Adaptive #55\b/);
  assert.match(await page.locator("#bvh-timeline li").last().innerText(), /seq 21 · prune_node N1\b/);

  // Verify BVH highlighted timeline item stays strictly inside #bvh-timeline viewport across initial, reset, step, play, lang switch
  const assertBvhHighlightVisible = async (label) => {
    const geom = await page.evaluate(() => {
      const list = document.getElementById("bvh-timeline");
      const cur = list.querySelector(".is-current");
      if (!list || !cur) return null;
      const lr = list.getBoundingClientRect();
      const cr = cur.getBoundingClientRect();
      return {
        listTop: lr.top,
        listBottom: lr.bottom,
        curTop: cr.top,
        curBottom: cr.bottom,
        scrollY: window.scrollY,
      };
    });
    assert.ok(geom, `Missing highlighted BVH row at ${label}`);
    assert.ok(
      geom.curTop >= geom.listTop - 1.5 && geom.curBottom <= geom.listBottom + 1.5,
      `Highlighted BVH row scrolled out of list at ${label}: cur=[${geom.curTop.toFixed(1)}, ${geom.curBottom.toFixed(1)}] vs list=[${geom.listTop.toFixed(1)}, ${geom.listBottom.toFixed(1)}]`
    );
    return geom.scrollY;
  };
  await page.setViewportSize({ width: 1280, height: 720 });
  await page.click('button[data-bvh-dist="local"]');
  await assertBvhHighlightVisible("initial local 256");
  await page.locator("#bvh-reset").scrollIntoViewIfNeeded();
  const scrollBefore = await page.evaluate(() => window.scrollY);
  await page.click("#bvh-reset");
  assert.match(await page.textContent("#bvh-step-counter"), /^Step 0 \//);
  const scrollAfterReset = await assertBvhHighlightVisible("after reset");
  assert.equal(scrollAfterReset, scrollBefore, "BVH timeline scroll jumped outer page window.scrollY");
  await page.click("#bvh-step");
  assert.match(await page.textContent("#bvh-step-counter"), /^Step 1 \//);
  const scrollAfterStep = await assertBvhHighlightVisible("after step 1");
  assert.equal(scrollAfterStep, scrollBefore, "BVH step jumped outer page window.scrollY");
  // Language switch must preserve current BVH step & keep row visible
  await page.click("#lang-toggle");
  assert.match(await page.textContent("#bvh-step-counter"), /^步骤 1 \//);
  await assertBvhHighlightVisible("after lang toggle to zh");
  await page.click("#lang-toggle");
  // From the end step, clicking Play must IMMEDIATELY render Step 0 (not stall on last step)
  await page.click('button[data-bvh-dist="local"]');
  await assertBvhHighlightVisible("at end before play");
  await page.click("#bvh-play");
  assert.match(await page.textContent("#bvh-step-counter"), /^Step 0 \//, "Play from end did not immediately reset to Step 0");
  await assertBvhHighlightVisible("immediately after Play from end");
  await page.click("#bvh-play"); // pause

  // Verify 360px Fixed L12 HUD wraps cleanly without clipping pruned=0
  await page.setViewportSize({ width: 360, height: 844 });
  await page.click('button[data-bvh-path="fixed"]');
  await page.waitForTimeout(80);
  const hud360 = await page.evaluate(() => window.__MOONS2_LAB__.getHudMetrics());
  assert.ok(hud360 && hud360.lines.length >= 1, "Missing Fixed L12 HUD metrics at 360px");
  assert.ok(hud360.lines.join(" ").includes("pruned="), `Fixed L12 HUD missing pruned count: ${JSON.stringify(hud360)}`);
  assert.ok(hud360.maxLineRight <= hud360.canvasW - 4, `Fixed L12 HUD clipped at 360px: ${JSON.stringify(hud360)}`);
  await page.click('button[data-bvh-path="adaptive"]');
  await page.setViewportSize({ width: 1440, height: 900 });

  // 4b. Test M3 Spherical Geometry Lab (geometry-lab.html: M3b polygon_boolean + M3a polyline_query)
  await page.goto(`${srv.url}geometry-lab.html?lang=en&tool=intersection`, { waitUntil: "domcontentloaded" });
  await page.waitForFunction(() => window.__MOONS2_GEOM__?.getEngineInfo()?.ready === true, undefined, { timeout: 10000 });
  const geomInfo = await page.evaluate(() => window.__MOONS2_GEOM__.getEngineInfo());
  assert.equal(geomInfo.status, "wasm", `Expected WASM-GC on geometry-lab, got ${geomInfo.status}`);
  assert.equal(geomInfo.hasPolygonBoolean, true, "Engine missing polygon_boolean export");
  assert.equal(geomInfo.hasPolylineQuery, true, "Engine missing polyline_query export");

  // Verify official antimeridian holed swath fixture in BOTH WASM-GC and JS fallback
  const probeBoolean = () => page.evaluate(async () => {
    const { MoonS2Client } = await import("./shared/engine-client.js");
    const c = new MoonS2Client();
    await c.init();
    const res = c.polygonBoolean({
      operation: "intersection",
      a: [[[177, -12], [-177, -12], [-177, 12], [177, 12], [177, -12]]],
      b: [
        [[172, -9], [-172, -9], [-172, 9], [172, 9], [172, -9]],
        [[179, -3], [-179, -3], [-179, 3], [179, 3], [179, -3]],
      ],
    });
    return { status: c.status, version: c.version, res };
  });
  for (const backend of ["wasm", "js"]) {
    if (backend === "js") {
      await page.route(wasmUrl, (route) => route.fulfill({
        contentType: "application/wasm",
        body: Buffer.from([0, 97, 115, 109]),
      }));
    }
    const { status, version, res } = await probeBoolean();
    assert.equal(status, backend, `Expected backend ${backend}, got ${status}`);
    assert.equal(version, moduleVersion, `${backend} engine version must match moon.mod`);
    assert.equal(res.ok, true, `polygon_boolean failed on ${backend}: ${res.error}`);
    assert.equal(res.polygons.length, 1);
    assert.equal(res.polygons[0].length, 2);
    assert.equal(res.geojson.geometry.type, "MultiPolygon");
    assert.equal(res.geojson.geometry.coordinates.length, 2);
    assert.ok(Math.abs(res.area_a_sr - 0.04358303523852561) < 1e-12);
    assert.ok(Math.abs(res.area_b_sr - 0.08427344709398799) < 1e-12);
    assert.ok(Math.abs(res.area_sr - 0.02940870629761341) < 1e-12);
    assert.ok(Math.abs(res.delta_a_sr - (res.area_sr - res.area_a_sr)) < 1e-14);
    if (backend === "js") await page.unroute(wasmUrl);
  }
  console.log("Antimeridian holed polygon_boolean verified in WASM-GC and JS");

  // Verify default UI readouts for swath_seam
  assert.equal((await page.textContent("#bool-ratio-a")).trim(), "67.48%");
  const topoText = await page.textContent("#bool-topology-box");
  assert.ok(topoText.includes("1 component") && topoText.includes("MultiPolygon (2 parts)"), `Unexpected topology summary: ${topoText}`);

  // Verify live membership probes via GeoJSON shape_query + bilingual re-translation on language toggle
  assert.equal(await page.locator("#bool-probe-btns button").count(), 3);
  await page.locator("#bool-probe-btns button").nth(0).click();
  assert.ok((await page.textContent("#bool-probe-result")).includes("INSIDE A ∩ B"));
  await page.click("#lang-toggle");
  assert.ok((await page.textContent("#bool-probe-result")).includes("命中交集内部"), "Probe verdict did not re-translate on language switch");
  await page.click("#lang-toggle");
  assert.ok((await page.textContent("#bool-probe-result")).includes("INSIDE A ∩ B"));
  await page.locator("#bool-probe-btns button").nth(1).click();
  assert.ok((await page.textContent("#bool-probe-result")).includes("INSIDE A ∩ B"));
  await page.locator("#bool-probe-btns button").nth(2).click();
  assert.ok((await page.textContent("#bool-probe-result")).includes("OUTSIDE A ∩ B"));

  // Verify +3 deg shift eliminates the hole -> seam note & probe labels update dynamically without self-contradiction
  await page.fill("#bool-shift-lng", "3");
  await page.dispatchEvent("#bool-shift-lng", "input");
  const shift3TopoEn = await page.textContent("#bool-topology-box");
  assert.ok(shift3TopoEn.includes("0 holes"), `Expected 0 holes in +3° English topology box, got: ${shift3TopoEn}`);
  assert.ok(!shift3TopoEn.includes("with a hole"), `Contradictory 'with a hole' notice at +3°: ${shift3TopoEn}`);
  const probe2LabelShifted = (await page.locator("#bool-probe-btns button").nth(2).textContent()).trim();
  assert.equal(probe2LabelShifted, "[180°, 0°]", `Shifted probe label should drop stale '(Hole)' tag, got: ${probe2LabelShifted}`);
  await page.locator("#bool-probe-btns button").nth(2).click();
  assert.ok((await page.textContent("#bool-probe-result")).includes("INSIDE A ∩ B"), "At +3° shift [180°, 0°] should hit interior");
  await page.click("#lang-toggle");
  const shift3TopoZh = await page.textContent("#bool-topology-box");
  assert.ok(shift3TopoZh.includes("0 孔") && !shift3TopoZh.includes("带孔") && !shift3TopoZh.includes("单连通"), `Contradictory Chinese seam note at +3°: ${shift3TopoZh}`);
  await page.click("#lang-toggle");

  // Verify A <-> B swap preserves exact intersection area & reset restores initial hole + labels
  await page.click("#bool-reset");
  assert.ok((await page.locator("#bool-probe-btns button").nth(2).textContent()).includes("(Hole)"));
  const origArea = await page.evaluate(() => window.__MOONS2_GEOM__.getBooleanResult().area_sr);
  await page.click("#bool-swap");
  const swappedArea = await page.evaluate(() => window.__MOONS2_GEOM__.getBooleanResult().area_sr);
  assert.ok(Math.abs(origArea - swappedArea) < 1e-14, `Swap A<->B area drifted: ${origArea} vs ${swappedArea}`);
  await page.click("#bool-reset");

  // Verify 2D GeoJSON seam-split view: hides A/B toggles, keeps true stats when hiding res layer, preserves GeoJSON bytes, resists wheel zoom
  const geoJsonBeforeHide = await page.evaluate(() => JSON.stringify(window.__MOONS2_GEOM__.getBooleanResult().geojson));
  await page.click('button[data-bool-view="2d_geojson"]');
  assert.equal(await page.isDisabled("#bool-layer-a"), true);
  assert.ok((await page.evaluate(() => window.__MOONS2_GEOM__.getLastGeoJsonBadge())).includes("MultiPolygon (2 parts)"));
  await page.uncheck("#bool-layer-res");
  const hiddenBadge = await page.evaluate(() => window.__MOONS2_GEOM__.getLastGeoJsonBadge());
  assert.ok(hiddenBadge.includes("MultiPolygon (2 parts)") && hiddenBadge.includes("Layer hidden"), `Hiding result layer fabricated null badge: ${hiddenBadge}`);
  assert.equal(await page.evaluate(() => JSON.stringify(window.__MOONS2_GEOM__.getBooleanResult().geojson)), geoJsonBeforeHide);
  await page.check("#bool-layer-res");
  // Wheel event on 2d_geojson stays full-width without crashing or altering badge
  const boolCanvasBox = await page.locator("#bool-canvas").boundingBox();
  await page.mouse.move(boolCanvasBox.x + boolCanvasBox.width / 2, boolCanvasBox.y + boolCanvasBox.height / 2);
  await page.mouse.wheel(0, -120);
  await page.click('button[data-bool-view="3d"]');
  assert.equal(await page.isDisabled("#bool-layer-a"), false);

  // Verify North Pole Annulus rigid sphere shift + continuous 3D camera orbit across 90°N without gimbal jump
  await page.click('button[data-bool-preset="polar_annulus"]');
  const polarOrbitJump = await page.evaluate(() => {
    const b0 = window.__MOONS2_GEOM__.getBooleanCameraBasis();
    const b1 = window.__MOONS2_GEOM__.orbitBooleanCamera(0, -0.08);
    const dotR = b0.r[0] * b1.r[0] + b0.r[1] * b1.r[1] + b0.r[2] * b1.r[2];
    return Math.acos(Math.max(-1, Math.min(1, dotR))) * (180 / Math.PI);
  });
  assert.ok(polarOrbitJump < 5, `3D camera gimbal jump across North Pole: ${polarOrbitJump.toFixed(2)} deg`);
  await page.click('button[data-bool-view="2d_centered"]');
  await page.click('button[data-bool-view="3d"]');
  const polarAreaB0 = await page.evaluate(() => window.__MOONS2_GEOM__.getBooleanResult().area_b_sr);
  await page.fill("#bool-shift-lat", "6");
  await page.dispatchEvent("#bool-shift-lat", "input");
  const polarResShifted = await page.evaluate(() => window.__MOONS2_GEOM__.getBooleanResult());
  assert.equal(polarResShifted.ok, true, `Polar rigid shift failed: ${polarResShifted.error}`);
  assert.ok(Math.abs(polarResShifted.area_b_sr - polarAreaB0) < 1e-8, `Rigid sphere shift failed area conservation: ${polarAreaB0} vs ${polarResShifted.area_b_sr}`);

  // Verify hole_split produces 2 components and edge_contact produces empty geometry
  await page.click('button[data-bool-preset="hole_split"]');
  const splitRes = await page.evaluate(() => window.__MOONS2_GEOM__.getBooleanResult());
  assert.equal(splitRes.polygons.length, 2, `Expected 2 components on hole_split, got ${splitRes.polygons.length}`);
  await page.click('button[data-bool-preset="edge_contact"]');
  const contactRes = await page.evaluate(() => window.__MOONS2_GEOM__.getBooleanResult());
  assert.equal(contactRes.area_sr, 0);
  assert.equal(contactRes.polygons.length, 0);
  assert.equal(contactRes.geojson.geometry, null);
  // Empty valid intersection must still allow probe click and show honest empty verdict + null (0 parts) in 2d_geojson
  assert.equal(await page.locator("#bool-probe-btns button").nth(0).isDisabled(), false);
  await page.locator("#bool-probe-btns button").nth(0).click();
  assert.ok((await page.textContent("#bool-probe-result")).includes("A ∩ B is empty"));
  await page.click('button[data-bool-view="2d_geojson"]');
  assert.ok((await page.evaluate(() => window.__MOONS2_GEOM__.getLastGeoJsonBadge())).includes("null (0 parts)"));
  await page.click('button[data-bool-view="3d"]');

  // Verify ALL unsupported M3c operations honestly report UnsupportedOperation and disable export & probes
  for (const op of ["union", "difference", "symmetric_difference"]) {
    await page.click(`button[data-bool-op="${op}"]`);
    const opRes = await page.evaluate(() => window.__MOONS2_GEOM__.getBooleanResult());
    assert.equal(opRes.ok, false, `Expected ${op} to fail honestly`);
    assert.equal(opRes.error_code, "UnsupportedOperation", `Expected UnsupportedOperation for ${op}, got ${opRes.error_code}`);
    assert.equal(await page.isVisible("#bool-op-notice"), true);
    assert.equal((await page.textContent("#bool-area-res")).trim(), "—");
    assert.equal(await page.isDisabled("#bool-export"), true);
    assert.equal(await page.locator("#bool-probe-btns button").nth(0).isDisabled(), true, `Probe buttons must be disabled on unsupported op ${op}`);
  }
  await page.click("#bool-back-intersection");
  assert.equal(await page.evaluate(() => window.__MOONS2_GEOM__.getBooleanResult().ok), true);

  // Verify Tab 2: M3a Polyline Query & Clip
  await page.click('button[data-tool="polyline"]');
  const polyLen = (await page.textContent("#poly-length-km")).trim();
  assert.equal(polyLen, "1334.34 km", `Unexpected antimeridian polyline length: ${polyLen}`);
  assert.equal((await page.textContent("#poly-clip-count")).trim(), "2");
  assert.ok((await page.textContent("#poly-nearest-param")).includes("0.500"));

  // Verify t=0 and t=1 boundary interpolation + 2D click probe placement sync
  await page.fill("#poly-interp", "0");
  await page.dispatchEvent("#poly-interp", "input");
  assert.equal((await page.textContent("#poly-interp-coord")).trim(), "174.00°, 0.00°");
  await page.fill("#poly-interp", "1");
  await page.dispatchEvent("#poly-interp", "input");
  assert.equal((await page.textContent("#poly-interp-coord")).trim(), "-174.00°, 0.00°");
  await page.click('button[data-poly-view="2d_centered"]');
  const polyBox = await page.locator("#poly-canvas").boundingBox();
  await page.mouse.click(polyBox.x + polyBox.width * 0.38, polyBox.y + polyBox.height * 0.35);
  const probeOutAfterClick = await page.textContent("#poly-probe-lng-out");
  assert.ok(!probeOutAfterClick.startsWith("+0.00°"), `2D click did not sync probe offset readout: ${probeOutAfterClick}`);

  // Verify east_china preset: clicking near 90% width syncs slider bounds/value cleanly; ArrowLeft/ArrowRight moves exactly 0.25° without jump or lat drift
  await page.click('button[data-poly-preset="east_china"]');
  assert.equal((await page.textContent("#poly-clip-count")).trim(), "2");
  await page.click('button[data-poly-view="2d_centered"]');
  const ecBox = await page.locator("#poly-canvas").boundingBox();
  await page.mouse.click(ecBox.x + ecBox.width * 0.9, ecBox.y + ecBox.height * 0.5);
  const p0 = await page.evaluate(() => ({
    probe: window.__MOONS2_GEOM__.getPolylineProbe(),
    sliderLng: Number(document.getElementById("poly-probe-lng").value),
    sliderLat: Number(document.getElementById("poly-probe-lat").value),
    outLng: document.getElementById("poly-probe-lng-out").textContent,
  }));
  assert.ok(p0.sliderLng > 8, `Expected east_china 90% click to expand slider beyond +8°, got ${p0.sliderLng}`);
  assert.ok(p0.outLng.includes(p0.sliderLng.toFixed(2)), `Slider value (${p0.sliderLng}) disagreed with label (${p0.outLng})`);
  await page.focus("#poly-probe-lng");
  await page.keyboard.press("ArrowLeft");
  const pLeft = await page.evaluate(() => window.__MOONS2_GEOM__.getPolylineProbe());
  assert.ok(Math.abs((p0.probe[0] - pLeft[0]) - 0.25) < 1e-6, `ArrowLeft jumped instead of stepping 0.25°: ${p0.probe[0]} -> ${pLeft[0]}`);
  assert.ok(Math.abs(p0.probe[1] - pLeft[1]) < 1e-6, `ArrowLeft drifted latitude: ${p0.probe[1]} -> ${pLeft[1]}`);
  await page.keyboard.press("ArrowRight");
  const pRight = await page.evaluate(() => window.__MOONS2_GEOM__.getPolylineProbe());
  assert.ok(Math.abs(pRight[0] - p0.probe[0]) < 1e-6, `ArrowRight did not return to original lng: ${pRight[0]} vs ${p0.probe[0]}`);
  assert.ok(Math.abs(pRight[1] - p0.probe[1]) < 1e-6, `ArrowRight drifted latitude: ${pRight[1]} vs ${p0.probe[1]}`);

  await page.click('button[data-poly-preset="boundary_edge"]');
  assert.equal((await page.textContent("#poly-clip-count")).trim(), "1");
  await page.click('button[data-poly-boundary="open"]');
  assert.equal((await page.textContent("#poly-clip-count")).trim(), "0");
  await page.click('button[data-poly-boundary="closed"]');
  assert.equal((await page.textContent("#poly-clip-count")).trim(), "1");

  // 5. True bounding-rect viewport & container non-clipping audit (defeats overflow-x: clip blind spots)
  // Covers EN + ZH across mobile, critical desktop widths (1185/1200/1240/1280), and full desktop sizes
  const criticalStudioAudit = [
    [320, 640],
    [360, 800],
    [390, 844],
    [1185, 800],
    [1200, 800],
    [1240, 800],
    [1280, 720],
  ];
  const fullViewports = [
    [1920, 1080],
    [1440, 900],
    [1366, 768],
    [1280, 720],
    [1024, 768],
    [390, 844],
    [360, 800],
  ];
  const checkViewportBounds = async (label, width) => {
    const res = await page.evaluate((vw) => {
      const doc = document.documentElement;
      const violations = [];
      const selectors = [
        ".studio-shell",
        ".workspace",
        ".stage-pane",
        ".hero-stage",
        ".stage-card",
        ".topbar-controls",
        "#lang-toggle",
        "#btn-pause-curve",
        "#btn-reset-view",
        ".preset-chip",
        "[data-hero-scene]",
        ".stage-bar-right .segmented",
      ];
      for (const sel of selectors) {
        for (const el of document.querySelectorAll(sel)) {
          const style = getComputedStyle(el);
          if (style.display === "none" || style.visibility === "hidden") continue;
          const r = el.getBoundingClientRect();
          if (r.width === 0 && r.height === 0) continue;
          if (r.right > vw + 1.5 || r.left < -1.5) {
            violations.push({ sel, text: (el.textContent || "").trim().slice(0, 24), left: Number(r.left.toFixed(1)), right: Number(r.right.toFixed(1)), vw });
          }
        }
      }
      for (const card of document.querySelectorAll(".stage-card, .hero-stage")) {
        const cr = card.getBoundingClientRect();
        if (cr.width <= 0) continue;
        for (const child of card.querySelectorAll(".stage-bar-right .segmented, [data-hero-scene]")) {
          const sr = child.getBoundingClientRect();
          if (sr.width === 0) continue;
          if (sr.right > cr.right + 1.5) {
            violations.push({ sel: "card-clip", text: (child.textContent || "").trim().slice(0, 24), right: Number(sr.right.toFixed(1)), cardRight: Number(cr.right.toFixed(1)) });
          }
        }
      }
      return {
        scrollW: doc.scrollWidth,
        clientW: doc.clientWidth,
        diff: doc.scrollWidth - doc.clientWidth,
        violations,
      };
    }, width);
    assert.ok(res.diff <= 1, `Horizontal overflow on ${label}: scrollW=${res.scrollW}, clientW=${res.clientW}`);
    assert.equal(res.violations.length, 0, `Clipped/out-of-viewport controls on ${label}: ${JSON.stringify(res.violations)}`);
  };

  // 5a. Studio & Home bilingual critical-width checks (EN + ZH across 320..1280px)
  for (const [width, height] of criticalStudioAudit) {
    await page.setViewportSize({ width, height });
    for (const lang of ["zh", "en"]) {
      await page.goto(`${srv.url}?lang=${lang}`, { waitUntil: "domcontentloaded" });
      await page.waitForFunction(() => document.getElementById("engine-badge")?.dataset?.state === "ready", undefined, { timeout: 10000 });
      await page.waitForTimeout(80);
      await checkViewportBounds(`Studio(${lang})@${width}x${height}`, width);

      await page.goto(`${srv.url}home.html?lang=${lang}`, { waitUntil: "domcontentloaded" });
      await page.waitForFunction(() => document.getElementById("home-engine-badge")?.dataset?.state === "ready", undefined, { timeout: 10000 });
      await page.waitForTimeout(80);
      await checkViewportBounds(`Home(${lang})@${width}x${height}`, width);
    }
  }

  // 5b. Full 7-viewport x 6-view sweep
  const pages = [
    { rel: "?lang=zh", ready: () => document.getElementById("engine-badge")?.dataset?.state === "ready" },
    { rel: "home.html?lang=zh", ready: () => document.getElementById("home-engine-badge")?.dataset?.state === "ready" },
    { rel: "benchmarks.html?lang=zh", ready: () => window.__MOONS2_BENCH__?.getRowCount() === 357 },
    { rel: "index-lab.html?lang=zh&scene=bvh", ready: () => window.__MOONS2_LAB__?.getTraceSummary()?.eventCount > 0 },
    { rel: "geometry-lab.html?lang=zh&tool=intersection", ready: () => window.__MOONS2_GEOM__?.getBooleanResult()?.ok === true },
    { rel: "geometry-lab.html?lang=zh&tool=polyline", ready: () => window.__MOONS2_GEOM__?.getPolylineResult()?.ok === true },
  ];
  for (const [width, height] of fullViewports) {
    await page.setViewportSize({ width, height });
    for (const entry of pages) {
      await page.goto(`${srv.url}${entry.rel}`, { waitUntil: "domcontentloaded" });
      await page.waitForFunction(entry.ready, undefined, { timeout: 10000 });
      await page.waitForTimeout(80);
      await checkViewportBounds(`${entry.rel}@${width}x${height}`, width);
    }
  }

  // Assert zero console/page errors across the entire normal browsing & 7-viewport test suite
  assert.equal(consoleErrors.length, 0, `Console errors: ${consoleErrors.join("; ")}`);
  assert.equal(pageErrors.length, 0, `Page errors: ${pageErrors.join("; ")}`);

  // 6. Isolated fault-injection tests (missing CSV, legacy 4-export engine, and total engine load failure)
  await page.setViewportSize({ width: 1440, height: 900 });

  // 6a. Missing CSV error honesty on benchmarks.html
  breakCsv = true;
  await page.goto(`${srv.url}benchmarks.html?lang=en`, { waitUntil: "domcontentloaded" });
  await page.waitForFunction(() => !document.getElementById("bench-error")?.hidden, undefined, { timeout: 5000 });
  const errMsg = await page.textContent("#bench-error");
  assert.ok(errMsg.includes("Failed to load"), `Expected honest CSV load error, got: ${errMsg}`);
  breakCsv = false;

  // 6b. Total engine failure on geometry-lab.html must stay visible (never swallowed by switchTool)
  const jsUrl = "**/engine/moons2.js*";
  await page.route(wasmUrl, (route) => route.fulfill({ contentType: "application/wasm", body: Buffer.from([0, 97, 115, 109]) }));
  await page.route(jsUrl, (route) => route.fulfill({ contentType: "application/javascript", body: "export const broken = true;" }));
  await page.goto(`${srv.url}geometry-lab.html?lang=en&tool=intersection`, { waitUntil: "domcontentloaded" });
  await page.waitForFunction(() => document.getElementById("geom-engine-badge")?.dataset?.state === "error", undefined, { timeout: 10000 });
  assert.equal(await page.isVisible("#geom-error"), true, "Engine load failure banner was swallowed on geometry-lab.html");
  assert.equal(await page.isDisabled("#bool-export"), true);
  await page.unroute(jsUrl);
  await page.unroute(wasmUrl);

  // 6c. Legacy 4-export engine (no polygon_boolean / polyline_query) graceful degradation
  await page.route(wasmUrl, (route) => route.fulfill({ contentType: "application/wasm", body: Buffer.from([0, 97, 115, 109]) }));
  await page.route(jsUrl, (route) => route.fulfill({
    contentType: "application/javascript",
    body: `
      export function version() { return "0.1.2"; }
      export function inspect_point() { return JSON.stringify({ ok: true }); }
      export function cover_query() { return JSON.stringify({ ok: true, cells: [] }); }
      export function shape_query() { return JSON.stringify({ ok: true, shape_count: 1, queries: [{ type: "closest_edge", results: [] }] }); }
    `,
  }));
  await page.goto(`${srv.url}geometry-lab.html?lang=en&tool=intersection`, { waitUntil: "domcontentloaded" });
  await page.waitForFunction(() => window.__MOONS2_GEOM__?.getEngineInfo()?.ready === true, undefined, { timeout: 10000 });
  assert.equal((await page.textContent("#geom-engine-badge")).trim(), "Legacy Engine (No M3)");
  assert.equal(await page.isVisible("#geom-error"), true);
  assert.ok((await page.textContent("#geom-error")).includes("UnsupportedEngine"));
  assert.equal(await page.isDisabled("#bool-export"), true);
  await page.unroute(jsUrl);
  await page.unroute(wasmUrl);

  console.log(
    "MoonS2 Web Suite E2E PASSED (CSV SHA-256 parity, Home live globe + 336.3 KiB / 136x4 specs, Benchmarks 357+72 + break-even + missing-CSV honesty, Index Lab live BVH/Fixed/Scan trace + partial/failure/edge_id checks, Geometry Lab M3b polygon_boolean WASM/JS + M3c honesty + M3a polyline_query + polar continuity + legacy/failure degradation, 0 overflow & 0 card clip across 7 viewports x 6 views, 0 console/page errors)."
  );
} finally {
  await browser.close();
  await srv.close();
}
