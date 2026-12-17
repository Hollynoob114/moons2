// MoonS2 Brand Overview page controller
// Drives an interactive mini 3D Globe powered by the real MoonBit WASM-GC / JS engine.

import { GlobeRenderer } from "./globe.js";
import { MoonS2Client } from "./shared/engine-client.js";
import {
  readInitialLang,
  readInitialSheet,
  persistLang,
  syncNavLinks,
  bindSheetButtons,
} from "./shared/site-shell.js";

const HERO_SCENES = {
  trans_pacific: {
    region: { type: "route", aLat: 39.9042, aLng: 116.4074, bLat: 37.7749, bLng: -122.4194, corridorKm: 240 },
    payload: { mode: "route", a_lat: 39.9042, a_lng: 116.4074, b_lat: 37.7749, b_lng: -122.4194, corridor_km: 240, min_level: 3, max_level: 10, max_cells: 24, interior: false },
    camera: { lat: 46, lng: 178.5, zoom: 1.06 },
  },
  north_pole: {
    region: { type: "cap", lat: 90, lng: 0, radiusKm: 1350 },
    payload: { mode: "cap", lat: 90, lng: 0, radius_km: 1350, min_level: 2, max_level: 10, max_cells: 24, interior: false },
    camera: { lat: 86, lng: 20, zoom: 1.06 },
  },
  fiji: {
    region: { type: "rect", swLat: -20.5, swLng: 176.2, neLat: -15.2, neLng: -177.8 },
    payload: { mode: "rect", sw_lat: -20.5, sw_lng: 176.2, ne_lat: -15.2, ne_lng: -177.8, min_level: 4, max_level: 12, max_cells: 16, interior: false },
    camera: { lat: -17.85, lng: 179.2, zoom: 3.4 },
  },
  ring_harbor: {
    region: {
      type: "polygon",
      rings: [
        [[24.5, 118.0], [23.8, 129.5], [33.2, 132.0], [35.4, 121.0], [29.8, 117.2]],
        [[27.4, 122.2], [31.2, 122.8], [30.6, 127.6], [26.8, 126.8]],
      ],
    },
    payload: {
      mode: "polygon",
      lng_first: false,
      rings: [
        [[24.5, 118.0], [23.8, 129.5], [33.2, 132.0], [35.4, 121.0], [29.8, 117.2]],
        [[27.4, 122.2], [31.2, 122.8], [30.6, 127.6], [26.8, 126.8]],
      ],
      min_level: 4, max_level: 12, max_cells: 24, interior: false,
    },
    camera: { lat: 29.5, lng: 124.5, zoom: 2.3 },
  },
};

const I18N = {
  en: {
    "doc.title": "MoonS2 — Spherical Geometry & Spatial Indexing in Pure MoonBit",
    "nav.home": "Overview",
    "nav.studio": "Studio",
    "nav.indexLab": "Index Lab",
    "nav.benchmarks": "Benchmarks",
    "sheet.observatory": "Observatory",
    "sheet.cyanotype": "Cyanotype",
    "sheet.parchment": "Parchment",
    "hero.meta": "Pure MoonBit · Zero External Dependencies · WASM-GC / JS / WASM / Native",
    "hero.title": "Spherical geometry and adaptive spatial indexing on S².",
    "hero.desc": "A clean-room MoonBit implementation inspired by Google S2 Geometry: 64-bit Hilbert cell indexing, exact BigInt + SoS predicates, antimeridian-safe covering, and an adaptive 3D bounding-box tree for closest-edge queries.",
    "hero.ctaStudio": "Launch 3D Studio",
    "hero.ctaLab": "Open Index Lab",
    "hero.ctaBench": "Explore Benchmarks",
    "spec.engine": "WASM-GC binary",
    "spec.tests": "All-target tests",
    "spec.error": "Max oracle error",
    "spec.license": "License",
    "scene.pacific": "Beijing → SF",
    "scene.pole": "North Pole",
    "scene.fiji": "Fiji ±180°",
    "scene.harbor": "Holed Bay",
    "ev.title": "Measured & independently verified (M2.5)",
    "ev.scope": "Snapshot 2026-12-17 · Ryzen 9 7940H · MoonBit 1.0.0-rc1",
    "ev.c1Title": "Mean points tested / query",
    "ev.c1Desc": "In the 5,000-point local cluster where fixed L12 puts all 5,000 points into one bucket, adaptive BVH splits into 233 leaves and tests 987 points across 32 queries (specific local-cluster benchmark).",
    "ev.c2Title": "Differential benchmark checks",
    "ev.c2Desc": "357 matrix rows + 72 small-set ablations verified against independent JS geometry references, plus 75,672 randomized queries and 26 source fault injections.",
    "ev.c3Title": "Adversarial counterexample fix",
    "ev.c3Desc": "On 1,200 distant 150° arcs plus one nearby point, great-circle axis-bound intersection cut edges tested per query from 1,201 down to 1.",
    "ev.c4Title": "WASM-GC adaptive query",
    "ev.c4Desc": "Archived local 5,000-point closest-edge query (build 2.458 ms; 521-query break-even vs. chord² scan). Small sets ≤32 points automatically fall back to direct scan.",
    "cap.title": "Core spherical geometry stack",
    "cap.link": "Inspect full benchmark matrix →",
    "cap.1Title": "64-bit Hilbert S2CellId",
    "cap.1Desc": "3-bit cube face + up to 60-bit Hilbert curve position (L0–L30, sub-cm² precision) + sentinel LSB. Exact 7-neighbor corner and 8-neighbor cross-face topology.",
    "cap.2Title": "Exact BigInt + SoS predicates",
    "cap.2Desc": "Three-stage orientation filter: fast IEEE float check → exact dyadic BigInt 3×3 determinant → 13-term deterministic Simulation of Simplicity tie-breaker.",
    "cap.3Title": "Adaptive 3D BVH closest-edge",
    "cap.3Desc": "Load-driven 3D bounding-box hierarchy separate from S2 covering. Supports incremental inserts, top-k, strict distance bounds, and stable ID tie-breaking.",
    "cap.4Title": "Antimeridian & polar regions",
    "cap.4Desc": "S2Cap, wrapped S2LatLngRect, holed S2Polygon, great-circle route corridor covering, and seam-safe RFC 7946 GeoJSON import/export.",
    "use.title": "Interactive scenarios (live MoonBit engine)",
    "use.link": "Open Index Lab →",
    "use.s1Tag": "Closest-Edge · Adaptive vs Fixed",
    "use.s1Title": "Guangzhou urban proximity search",
    "use.s1Desc": "Click or drag a query crosshair across demo facilities in Guangzhou to inspect top-k distances and verify adaptive vs. fixed parity.",
    "use.s2Tag": "Antimeridian · Route Corridor",
    "use.s2Title": "Trans-Pacific flight corridor",
    "use.s2Desc": "Adjust great-circle half-width from Beijing to San Francisco across ±180°, track cell count & cover ratio, and export RFC 7946 GeoJSON.",
    "use.s3Tag": "Holed Polygon · Containment",
    "use.s3Title": "Holed maritime geofence",
    "use.s3Desc": "Move a live probe between outer shell, excluded interior hole, and boundary to inspect real contains_point and closest_edge responses.",
    "dev.title": "Developer usage & repository build",
    "dev.status": "Status: source repository (not yet published to mooncakes.io)",
    "dev.copy": "Copy",
    "dev.copied": "Copied",
    "dev.verifyTitle": "Local verification commands",
    "footer.note": "MoonS2 · Pure MoonBit spherical geometry & adaptive spatial index · Apache-2.0",
    "lang.switch": "中文",
  },
  zh: {
    "doc.title": "MoonS2 — 纯 MoonBit 球面几何与自适应空间索引库",
    "nav.home": "概览",
    "nav.studio": "工作台",
    "nav.indexLab": "索引实验室",
    "nav.benchmarks": "性能基准",
    "sheet.observatory": "观测夜",
    "sheet.cyanotype": "青蓝图",
    "sheet.parchment": "羊皮卷",
    "hero.meta": "纯 MoonBit 净室实现 · 零第三方依赖 · WASM-GC / JS / WASM / Native",
    "hero.title": "球面几何计算与自适应空间索引引擎。",
    "hero.desc": "致敬 Google S2 数学理论的纯 MoonBit 开源几何库：64 位希尔伯特单元索引、BigInt + SoS 精确球面谓词、跨国际日期变更线无撕裂覆盖，以及面向最近边查询的 M2.5 自适应三维包围盒树。",
    "hero.ctaStudio": "进入 3D 地球工作台",
    "hero.ctaLab": "打开空间索引实验室",
    "hero.ctaBench": "查看性能基准数据",
    "spec.engine": "WASM-GC 体积",
    "spec.tests": "四目标测试",
    "spec.error": "最大对拍角误差",
    "spec.license": "开源协议",
    "scene.pacific": "北京 → 旧金山",
    "scene.pole": "北极点",
    "scene.fiji": "斐济 ±180°",
    "scene.harbor": "带孔海湾",
    "ev.title": "实测与独立差分验证（M2.5 归档）",
    "ev.scope": "2026-12-17 快照 · Ryzen 9 7940H · MoonBit 1.0.0-rc1",
    "ev.c1Title": "局部 5,000 点单次平均检查数",
    "ev.c1Desc": "原固定 L12 可能将局部 5,000 点全放入同一桶；自适应树将其拆分为 233 个叶节点，32 次查询仅检查 987 个点（特定局部密集实验场景）。",
    "ev.c2Title": "归档基准逐项独立校验",
    "ev.c2Desc": "主性能矩阵 357 行 + 小集合对照 72 行全部通过独立 JS 参考复核，另含 75,672 次随机查询差分与 26 次源码故障注入拦截。",
    "ev.c3Title": "独立复审性能反例修复",
    "ev.c3Desc": "针对 1,200 条远端 150° 长弧加 1 个近点的反例，通过大圆轴向极值交集约束将每次检查边数由 1,201 条降至 1 条。",
    "ev.c4Title": "WASM-GC 自适应单次查询",
    "ev.c4Desc": "局部 5,000 点归档实测查询耗时（建库 2.458 ms，复用 521 次相对弦长全扫回本）；≤32 点小集合自动回退线性扫描。",
    "cap.title": "核心球面几何能力",
    "cap.link": "查看完整性能矩阵 →",
    "cap.1Title": "64 位希尔伯特 S2CellId",
    "cap.1Desc": "3 位立方体面号 + 至多 60 位希尔伯特编码（L0–L30，亚平方厘米级精度）+ 哨兵位，精确支持顶角 7 邻域与跨面 8 邻域。",
    "cap.2Title": "三阶段精确球面谓词",
    "cap.2Desc": "快速浮点初筛 → 任意精度二进分数 BigInt 3×3 行列式 → 13 项确定性 Simulation of Simplicity 退化破平局。",
    "cap.3Title": "M2.5 自适应 3D 包围盒索引",
    "cap.3Desc": "与 S2 覆盖解耦的三维包围盒层次树，专注最近边加速；支持增量追加、top-k、严格距离上限与稳定 ID 排序。",
    "cap.4Title": "极区与跨日界线区域覆盖",
    "cap.4Desc": "支持 S2Cap、跨 ±180° 矩形、带孔多边形与大圆航线走廊覆盖，内置接缝安全 RFC 7946 GeoJSON 读写。",
    "use.title": "真实业务场景体验（实时 MoonBit 引擎）",
    "use.link": "进入空间索引实验室 →",
    "use.s1Tag": "最近边检索 · 自适应对照固定层级",
    "use.s1Title": "广州城市附近设施检索",
    "use.s1Desc": "在广州珠江新城演示设施点云上点击移动查询点，实时查看 top-k 最近设施与 adaptive / fixed 一致性对比。",
    "use.s2Tag": "跨 ±180° 反子午线 · 航线走廊",
    "use.s2Title": "北京至旧金山跨太平洋航线",
    "use.s2Desc": "动态调节大圆航线走廊半宽，实时观察跨日界线连续覆盖、单元数量与覆盖倍率变化，并导出 GeoJSON。",
    "use.s3Tag": "带孔多边形 · 电子围栏判定",
    "use.s3Title": "带孔海湾电子围栏探针",
    "use.s3Desc": "点击切换外壳内部、内孔排除区与围栏外探针位置，查看引擎真实 contains_point 与 closest_edge 返回结果。",
    "dev.title": "开发者使用与本地验证",
    "dev.status": "当前状态：开源仓库源码构建（尚未正式发布至 mooncakes.io）",
    "dev.copy": "复制",
    "dev.copied": "已复制",
    "dev.verifyTitle": "本地构建与离线验证命令",
    "footer.note": "MoonS2 · 纯 MoonBit 球面几何与自适应空间索引 · Apache-2.0",
    "lang.switch": "EN",
  },
};

class HomeController {
  constructor() {
    this.lang = readInitialLang();
    this.sheet = readInitialSheet();
    this.sceneId = "trans_pacific";
    this.client = new MoonS2Client();

    this.globe = new GlobeRenderer(document.getElementById("hero-canvas"), {});
    this.globe.setLayers({ hilbert: true, cubeFaces: false, coastlines: true });

    this._applySheet = bindSheetButtons((s) => {
      this.sheet = s;
      this.globe.refreshPalette();
      syncNavLinks(this.lang, this.sheet);
    });

    this._applySheet(this.sheet, false);
    this._applyLang(this.lang, false);
    this._bindEvents();
    this._boot();
  }

  t(k) {
    return (I18N[this.lang] && I18N[this.lang][k]) || I18N.en[k] || k;
  }

  _applyLang(lang, persist) {
    this.lang = persist ? persistLang(lang) : ((document.documentElement.lang = lang === "zh" ? "zh-CN" : "en"), lang);
    document.title = this.t("doc.title");
    for (const el of document.querySelectorAll("[data-i18n]")) {
      el.textContent = this.t(el.dataset.i18n);
    }
    document.getElementById("lang-toggle").textContent = this.t("lang.switch");
    syncNavLinks(this.lang, this.sheet);
  }

  _bindEvents() {
    document.getElementById("lang-toggle").addEventListener("click", () => {
      this._applyLang(this.lang === "zh" ? "en" : "zh", true);
      this._runScene(this.sceneId);
    });

    for (const btn of document.querySelectorAll("[data-hero-scene]")) {
      btn.addEventListener("click", () => {
        this.sceneId = btn.dataset.heroScene;
        for (const b of document.querySelectorAll("[data-hero-scene]")) {
          b.setAttribute("aria-pressed", String(b === btn));
        }
        this._runScene(this.sceneId);
      });
    }

    this._copyTimer = 0;
    document.getElementById("btn-copy-code").addEventListener("click", async () => {
      const btn = document.getElementById("btn-copy-code");
      const text = document.getElementById("quickstart-code").textContent;
      try {
        await navigator.clipboard.writeText(text);
        btn.textContent = this.t("dev.copied");
        if (this._copyTimer) clearTimeout(this._copyTimer);
        this._copyTimer = setTimeout(() => {
          this._copyTimer = 0;
          btn.textContent = this.t("dev.copy");
        }, 1400);
      } catch {
        // ignore clipboard denial
      }
    });
  }

  async _boot() {
    const badge = document.getElementById("home-engine-badge");
    const sc = HERO_SCENES[this.sceneId];
    this.globe.setRegion(sc.region);
    this.globe.flyTo(sc.camera.lat, sc.camera.lng, sc.camera.zoom);

    const res = await this.client.init();
    if (res.status === "wasm") {
      badge.dataset.state = "ready";
      badge.textContent = "WASM-GC";
    } else if (res.status === "js") {
      badge.dataset.state = "ready";
      badge.textContent = "MoonBit JS";
    } else {
      badge.dataset.state = "error";
      badge.textContent = res.status === "pending" ? "Pending" : "Error";
    }
    this._runScene(this.sceneId);
  }

  _runScene(id) {
    const sc = HERO_SCENES[id];
    if (!sc) return;
    this.globe.setRegion(sc.region);
    this.globe.flyTo(sc.camera.lat, sc.camera.lng, sc.camera.zoom);

    const readout = document.getElementById("hero-readout");
    if (!this.client.isReady()) {
      readout.textContent = "—";
      return;
    }
    const out = this.client.coverQuery({
      ...sc.payload,
      level_mod: 1,
      max_work: 20000,
      max_output_cells: 512,
    });
    if (out && out.ok && Array.isArray(out.cells)) {
      const cells = out.cells.map((c) => ({
        ...c,
        center: [c.center[1], c.center[0]],
        vertices: c.vertices.map((v) => [v[1], v[0]]),
      }));
      this.globe.setCells(cells);
      const ratio = Number.isFinite(out.cover_ratio) ? `${out.cover_ratio.toFixed(2)}×` : "—";
      readout.textContent =
        this.lang === "zh"
          ? `${cells.length} 单元 · 倍率 ${ratio} · ${out._elapsedMs.toFixed(2)} ms`
          : `${cells.length} cells · ratio ${ratio} · ${out._elapsedMs.toFixed(2)} ms`;
    } else {
      this.globe.setCells([]);
      readout.textContent = "—";
    }
  }
}

window.addEventListener("DOMContentLoaded", () => {
  new HomeController();
});
