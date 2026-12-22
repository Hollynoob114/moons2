// MoonS2 Brand Overview page controller
// The globe renders coverings from the MoonBit WASM-GC or JS engine.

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
    "nav.geometry": "Geometry",
    "nav.benchmarks": "Benchmarks",
    "sheet.observatory": "Observatory",
    "sheet.cyanotype": "Cyanotype",
    "sheet.parchment": "Parchment",
    "hero.meta": "Pure MoonBit · Zero External Dependencies · WASM-GC / JS / WASM / Native",
    "hero.title": "Spherical geometry and adaptive spatial indexing on S².",
    "hero.desc": "MoonS2 is a clean-room MoonBit library based on the published algorithms of Google S2 Geometry. It supports 64-bit Hilbert cell IDs, exact BigInt and SoS predicates, coverings across ±180° and an adaptive 3D bounding box tree for closest-edge queries.",
    "hero.ctaStudio": "Launch 3D Studio",
    "hero.ctaGeom": "Geometry Lab (M3)",
    "hero.ctaLab": "Open Index Lab",
    "hero.ctaBench": "Explore Benchmarks",
    "spec.engine": "WASM-GC binary",
    "spec.tests": "All-target tests",
    "spec.error": "Max angular error (M2.5)",
    "spec.license": "License",
    "scene.pacific": "Beijing → SF",
    "scene.pole": "North Pole",
    "scene.fiji": "Fiji ±180°",
    "scene.harbor": "Holed Bay",
    "ev.title": "M2.5 benchmark results",
    "ev.scope": "Snapshot 2026-12-17 · Ryzen 9 7940H · MoonBit 1.0.0-rc1",
    "ev.c1Title": "Points tested per query (mean)",
    "ev.c1Desc": "All 5,000 points in this cluster fall in one L12 cell. The adaptive BVH split them across 233 leaves and tested 987 points over 32 queries.",
    "ev.c2Title": "Query results checked",
    "ev.c2Desc": "An independent JavaScript implementation checked 32 results for each of 357 benchmark rows. Separate tests covered 72 small-set trials, 75,672 randomized queries and 26 source mutations.",
    "ev.c3Title": "Edges tested per query on long arcs",
    "ev.c3Desc": "The sample contains 1,200 distant 150° arcs and one nearby point. Tighter bounding boxes based on great-circle extrema let the search skip all 1,200 arcs.",
    "ev.c4Title": "WASM-GC adaptive query",
    "ev.c4Desc": "For 5,000 clustered points, the 2.458 ms build cost breaks even after 521 queries compared with a chord² scan. Sets of 32 points or fewer use a direct scan.",
    "cap.title": "Core spherical geometry stack",
    "cap.link": "Inspect full benchmark matrix →",
    "cap.1Title": "64-bit Hilbert S2CellId",
    "cap.1Desc": "3-bit cube face + up to 60-bit Hilbert curve position (L0–L30, sub-cm² precision) + sentinel LSB. Exact 7-neighbor corner and 8-neighbor cross-face topology.",
    "cap.2Title": "Exact BigInt + SoS predicates",
    "cap.2Desc": "Three-stage orientation filter: fast IEEE float check → exact dyadic BigInt 3×3 determinant → 13-term deterministic Simulation of Simplicity tie-breaker.",
    "cap.3Title": "Adaptive 3D BVH closest-edge",
    "cap.3Desc": "Load-driven 3D bounding-box hierarchy separate from S2 covering. Supports incremental inserts, top-k, strict distance bounds, and stable ID tie-breaking.",
    "cap.4Title": "Spherical Boolean & Polylines (M3)",
    "cap.4Desc": "Exact spherical polygon intersection across ±180° and poles (union/difference planned in M3c), plus geodesic polyline length, interpolation, projection, and holed clipping.",
    "use.title": "Interactive examples",
    "use.link": "Open Index Lab →",
    "use.s4Tag": "M3b · Spherical Boolean",
    "use.s4Title": "Spherical polygon intersection",
    "use.s4Desc": "Intersect holed polygons across ±180° and the North Pole with rigid sphere shifts, verifying spherical topology vs. GeoJSON seam splits.",
    "use.s5Tag": "M3a · Geodesic Polyline",
    "use.s5Title": "Polyline projection & holed clip",
    "use.s5Desc": "Measure geodesic tracks across ±180°, scrub fractional interpolation, inspect nearest-point projection, and compare closed vs. open clip boundaries.",
    "use.s6Tag": "M4-B · Live Trace Replay",
    "use.s6Title": "3D BVH & S2 traversal trace",
    "use.s6Desc": "Step through real MoonBit closest-edge traversal events: inspect 3D bounding-box pruning, collapsed subtrees, and fixed-level S2 queues.",
    "use.s1Tag": "Closest-Edge · Adaptive vs Fixed",
    "use.s1Title": "Guangzhou urban proximity search",
    "use.s1Desc": "Move the crosshair over sample data in Guangzhou to find the nearest k facilities and compare adaptive and fixed-level results.",
    "use.s2Tag": "Antimeridian · Route Corridor",
    "use.s2Title": "Trans-Pacific flight corridor",
    "use.s2Desc": "Adjust great-circle half-width from Beijing to San Francisco across ±180°, track cell count & cover ratio, and export RFC 7946 GeoJSON.",
    "use.s3Tag": "Holed Polygon · Containment",
    "use.s3Title": "Holed maritime geofence",
    "use.s3Desc": "Move the probe inside the geofence, into the hole or outside the outer ring. Compare the contains_point and closest_edge results at each location.",
    "dev.title": "Build and test locally",
    "dev.status": "Install from Mooncakes · moon add Hollynoob114/moons2@0.1.0",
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
    "nav.geometry": "几何运算",
    "nav.benchmarks": "性能基准",
    "sheet.observatory": "观测夜",
    "sheet.cyanotype": "青蓝图",
    "sheet.parchment": "羊皮卷",
    "hero.meta": "纯 MoonBit 净室实现 · 零第三方依赖 · WASM-GC / JS / WASM / Native",
    "hero.title": "球面几何计算与自适应空间索引引擎。",
    "hero.desc": "MoonS2 参考 Google S2 Geometry 的公开算法，支持 64 位希尔伯特单元索引、基于 BigInt 和 SoS 的精确球面谓词，以及跨 ±180° 经线的区域覆盖。自适应三维包围盒树用于加速最近边查询。",
    "hero.ctaStudio": "进入 3D 地球工作台",
    "hero.ctaGeom": "打开 M3 几何实验室",
    "hero.ctaLab": "打开空间索引实验室",
    "hero.ctaBench": "查看性能基准数据",
    "spec.engine": "WASM-GC 体积",
    "spec.tests": "四目标测试",
    "spec.error": "最大角距误差（M2.5）",
    "spec.license": "开源协议",
    "scene.pacific": "北京 → 旧金山",
    "scene.pole": "北极点",
    "scene.fiji": "斐济 ±180°",
    "scene.harbor": "带孔海湾",
    "ev.title": "M2.5 基准测试结果",
    "ev.scope": "2026-12-17 快照 · Ryzen 9 7940H · MoonBit 1.0.0-rc1",
    "ev.c1Title": "每次查询平均检查的点数",
    "ev.c1Desc": "在这组局部密集样本中，5,000 个点都落在同一个 L12 单元。自适应树将它们分到 233 个叶节点，32 次查询共检查了 987 个点。",
    "ev.c2Title": "核对的查询结果数",
    "ev.c2Desc": "主表共 357 行，每行 32 条查询结果，均与独立的 JavaScript 实现逐项核对。其余测试包括 72 组小集合对照、75,672 次随机查询和 26 次源码变异测试。",
    "ev.c3Title": "长弧样本中每次检查的边数",
    "ev.c3Desc": "样本包含 1,200 条远处的 150° 长弧和一个近点。用大圆在各坐标轴上的极值收紧包围盒后，查询可以跳过所有长弧，只检查近点。",
    "ev.c4Title": "WASM-GC 自适应单次查询",
    "ev.c4Desc": "在这组局部密集的 5,000 点样本中，建树耗时 2.458 ms。与弦长平方全扫相比，查询 521 次可抵消建树成本。纯点集不超过 32 个点时直接扫描。",
    "cap.title": "核心球面几何能力",
    "cap.link": "查看完整性能矩阵 →",
    "cap.1Title": "64 位希尔伯特 S2CellId",
    "cap.1Desc": "3 位立方体面号 + 至多 60 位希尔伯特编码（L0–L30，亚平方厘米级精度）+ 哨兵位，精确支持顶角 7 邻域与跨面 8 邻域。",
    "cap.2Title": "三阶段精确球面谓词",
    "cap.2Desc": "先用浮点数判断方向，必要时用 BigInt 精确计算 3×3 行列式。若结果仍为零，则用 13 项 Simulation of Simplicity 规则处理退化情况。",
    "cap.3Title": "M2.5 自适应 3D 包围盒索引",
    "cap.3Desc": "最近边查询单独使用三维包围盒树。支持增量插入、top-k 查询和距离上限，距离相同时按 ID 排序。",
    "cap.4Title": "M3 球面交集与折线裁剪",
    "cap.4Desc": "支持跨 ±180° 与极区的精确球面多边形交集（并/差/对称差规划于 M3c），以及大圆折线测距、里程插值、最近投影与带孔裁剪。",
    "use.title": "交互示例",
    "use.link": "进入空间索引实验室 →",
    "use.s4Tag": "M3b · 球面布尔交集",
    "use.s4Title": "跨日界线与极区多边形交集",
    "use.s4Desc": "对跨 ±180° 与北极带孔多边形执行实时交集与球面刚体平移，直观对比球面拓扑与 GeoJSON 切缝展开。",
    "use.s5Tag": "M3a · 球面大圆折线",
    "use.s5Title": "折线投影与带孔区域裁剪",
    "use.s5Desc": "测量跨 ±180° 折线长度、滑动里程插值、检查最近大圆垂足投影，并对比闭边界与开边界裁剪语义。",
    "use.s6Tag": "M4-B · 实时遍历轨迹回放",
    "use.s6Title": "3D 包围盒树与 S2 队列回放",
    "use.s6Desc": "单步回放 MoonBit 引擎真实输出的最近边查询事件，观察三维包围盒剪枝、折叠子树与固定层级队列。",
    "use.s1Tag": "最近边检索 · 自适应对照固定层级",
    "use.s1Title": "广州城市附近设施检索",
    "use.s1Desc": "在广州珠江新城的示例地图上移动十字光标，查看最近的 k 处设施，并比较自适应索引和固定层级索引的结果。",
    "use.s2Tag": "跨 ±180° 反子午线 · 航线走廊",
    "use.s2Title": "北京至旧金山跨太平洋航线",
    "use.s2Desc": "动态调节大圆航线走廊半宽，实时观察跨日界线连续覆盖、单元数量与覆盖倍率变化，并导出 GeoJSON。",
    "use.s3Tag": "带孔多边形 · 电子围栏判定",
    "use.s3Title": "带孔海湾电子围栏探针",
    "use.s3Desc": "将探针移到围栏内、孔内或外环之外，比较各处的 contains_point 和 closest_edge 结果。",
    "dev.title": "本地构建与测试",
    "dev.status": "从 Mooncakes 安装 · moon add Hollynoob114/moons2@0.1.0",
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
