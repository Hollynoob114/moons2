// MoonS2 Cartographic Observatory Studio controller.
// Live-wired to the compiled MoonBit WASM-GC engine (./engine/moons2.wasm) with
// honest JS ESM fallback (./engine/moons2.js), curated S2 presets, instant ZH/EN i18n,
// 64-bit S2CellId bit inspection, and RFC 7946 GeoJSON export.

import { GlobeRenderer, sampleCapBoundary, sampleRouteGeometry } from "./globe.js";

const I18N = {
  en: {
    "doc.title": "MoonS2 Globe Studio",
    "aria.projection": "Map projection",
    "aria.sheet": "Cartographic sheet",
    "aria.stage": "Interactive spherical geometry stage",
    "aria.canvas": "Interactive 3D orthographic globe rendering S2 geometry regions and Hilbert cells",
    "aria.presets": "Curated S2 geometry presets",
    "aria.inspector": "64-bit S2CellId inspector",
    "aria.dock": "Coverer and layer controls",
    "aria.mode": "Query mode",
    "proj.3d": "3D Globe",
    "proj.2d": "2D Map",
    "sheet.observatory": "Observatory",
    "sheet.cyanotype": "Cyanotype",
    "sheet.parchment": "Parchment",
    "controls.toggle": "Controls",
    "controls.close": "Hide",
    "preset.beijing": "Beijing 80 km",
    "preset.googleplex": "Googleplex 10 km",
    "preset.fiji": "Fiji ±180°",
    "preset.north_pole": "North Pole",
    "preset.trans_pacific": "Beijing to SF",
    "preset.ring_harbor": "Ring Harbor",
    "hud.reset": "Reset view",
    "hud.pause": "Pause curve",
    "hud.play": "Play curve",
    "inspector.title": "S2CellId inspector",
    "inspector.none": "None",
    "inspector.pending": "Waiting for MoonBit WASM-GC engine to compute cell tokens.",
    "inspector.hoverHint": "Hover or click a covered S2 cell to inspect its 64-bit layout.",
    "inspector.face": "Face",
    "inspector.level": "Level",
    "inspector.area": "Area",
    "inspector.legendFace": "3b face",
    "inspector.legendHilbert": "2L Hilbert",
    "inspector.legendSentinel": "1 sentinel",
    "dock.sheet": "Sheet",
    "dock.mode": "Query mode",
    "dock.coverer": "Region coverer",
    "dock.layers": "Layers",
    "dock.summary": "Covering summary",
    "mode.cap": "Cap",
    "mode.rect": "Rect",
    "mode.polygon": "Polygon",
    "mode.inspect": "Inspect",
    "param.radius": "Cap radius",
    "param.corridor": "Corridor width",
    "param.inspectLevel": "Inspect level",
    "param.maxCells": "Max cells",
    "param.minLevel": "Min level",
    "param.maxLevel": "Max level",
    "param.interior": "Interior covering only",
    "poly.undo": "Undo vertex",
    "poly.clear": "Clear",
    "layer.hilbert": "Hilbert curve",
    "layer.cube": "Cube faces",
    "layer.coast": "Coastlines",
    "summary.cells": "Cells",
    "summary.ratio": "Cover ratio",
    "summary.area": "Total area",
    "summary.verified": "Containment",
    "summary.pending": "Pending",
    "summary.pass": "Verified",
    "summary.fail": "Failed",
    "action.export": "Export GeoJSON",
    "action.copy": "Copy tokens",
    "action.reloadEngine": "Reconnect engine",
    "details.heading": "Coordinates, tokens, and engine",
    "badge.pending": "Engine pending",
    "badge.wasm": "WASM-GC",
    "badge.js": "MoonBit JS",
    "badge.error": "Engine error",
    "field.lat": "Center lat",
    "field.lng": "Center lng",
    "field.swLat": "South lat",
    "field.swLng": "West lng",
    "field.neLat": "North lat",
    "field.neLng": "East lng",
    "list.empty": "No computed S2 cells yet.",
    "note.exported": "GeoJSON exported.",
    "note.copied": "Cell tokens copied.",
    "note.tokenCopied": "Token copied.",
    "note.pending": "Build ./engine/moons2.wasm to enable live S2 cell computation.",
    "note.clickCap": "Click the globe to reposition the spherical cap.",
    "note.clickPolygon": "Click the globe to append polygon vertices.",
    "note.clickInspect": "Click any point on Earth to probe its S2CellId.",
    "lang.switch": "中文",
  },
  zh: {
    "doc.title": "MoonS2 球面几何观测台",
    "aria.projection": "地图投影",
    "aria.sheet": "制图主题",
    "aria.stage": "交互式球面几何画布",
    "aria.canvas": "交互式 3D 正射地球仪，渲染 S2 球面区域与希尔伯特单元覆盖",
    "aria.presets": "精选 S2 场景预设",
    "aria.inspector": "64 位 S2CellId 位布局检视器",
    "aria.dock": "覆盖器与图层控制面板",
    "aria.mode": "查询模式",
    "proj.3d": "3D 地球",
    "proj.2d": "2D 地图",
    "sheet.observatory": "观测夜",
    "sheet.cyanotype": "青蓝图",
    "sheet.parchment": "羊皮卷",
    "controls.toggle": "控制面板",
    "controls.close": "收起",
    "preset.beijing": "北京 80 km",
    "preset.googleplex": "谷歌总部 10 km",
    "preset.fiji": "斐济 ±180°",
    "preset.north_pole": "北极点",
    "preset.trans_pacific": "京旧大圆航线",
    "preset.ring_harbor": "带孔海湾",
    "hud.reset": "复位视角",
    "hud.pause": "暂停曲线",
    "hud.play": "播放曲线",
    "inspector.title": "S2CellId 位检视器",
    "inspector.none": "无",
    "inspector.pending": "等待构建 MoonBit WASM-GC 引擎以实时计算 S2 单元。",
    "inspector.hoverHint": "悬停或点击任意覆盖单元，查看 64 位希尔伯特位结构。",
    "inspector.face": "立方体面",
    "inspector.level": "层级",
    "inspector.area": "精确面积",
    "inspector.legendFace": "3 位面号",
    "inspector.legendHilbert": "2L 希尔伯特位",
    "inspector.legendSentinel": "1 哨兵位",
    "dock.sheet": "制图底图",
    "dock.mode": "查询模式",
    "dock.coverer": "区域覆盖器",
    "dock.layers": "地图图层",
    "dock.summary": "覆盖统计",
    "mode.cap": "球冠",
    "mode.rect": "矩形",
    "mode.polygon": "多边形",
    "mode.inspect": "探针",
    "param.radius": "球冠半径",
    "param.corridor": "航线走廊宽度",
    "param.inspectLevel": "探针层级",
    "param.maxCells": "最大单元数",
    "param.minLevel": "最小层级",
    "param.maxLevel": "最大层级",
    "param.interior": "仅内部覆盖",
    "poly.undo": "撤销顶点",
    "poly.clear": "清空",
    "layer.hilbert": "希尔伯特曲线",
    "layer.cube": "立方体六面",
    "layer.coast": "海岸线",
    "summary.cells": "单元数量",
    "summary.ratio": "覆盖倍率",
    "summary.area": "总覆盖面积",
    "summary.verified": "包含校验",
    "summary.pending": "待连接",
    "summary.pass": "已校验",
    "summary.fail": "未通过",
    "action.export": "导出 GeoJSON",
    "action.copy": "复制 Token",
    "action.reloadEngine": "重新连接引擎",
    "details.heading": "坐标编辑、单元列表与引擎",
    "badge.pending": "引擎待构建",
    "badge.wasm": "WASM-GC",
    "badge.js": "MoonBit JS",
    "badge.error": "引擎异常",
    "field.lat": "中心纬度",
    "field.lng": "中心经度",
    "field.swLat": "南纬下界",
    "field.swLng": "西经起点",
    "field.neLat": "北纬上界",
    "field.neLng": "东经终点",
    "list.empty": "尚未生成 S2 覆盖单元。",
    "note.exported": "已导出 GeoJSON 文件。",
    "note.copied": "已复制全部单元 Token。",
    "note.tokenCopied": "已复制单元 Token。",
    "note.pending": "请先构建 ./engine/moons2.wasm 以启用实时 S2 覆盖计算。",
    "note.clickCap": "点击地球任意位置移动球冠中心。",
    "note.clickPolygon": "点击地球添加球面多边形顶点。",
    "note.clickInspect": "点击地球任意位置查询对应 S2CellId。",
    "lang.switch": "EN",
  },
};

const PRESETS = {
  beijing: {
    id: "beijing",
    mode: "cap",
    region: { type: "cap", lat: 39.9042, lng: 116.4074, radiusKm: 80 },
    coverer: { maxCells: 16, minLevel: 6, maxLevel: 14, interior: false },
    camera: { lat: 39.0, lng: 116.5, zoom: 3.4 },
  },
  googleplex: {
    id: "googleplex",
    mode: "cap",
    region: { type: "cap", lat: 37.422, lng: -122.0841, radiusKm: 10 },
    coverer: { maxCells: 16, minLevel: 8, maxLevel: 16, interior: false },
    camera: { lat: 37.42, lng: -122.08, zoom: 8.0 },
  },
  fiji: {
    id: "fiji",
    mode: "rect",
    region: { type: "rect", swLat: -20.5, swLng: 176.2, neLat: -15.2, neLng: -177.8 },
    coverer: { maxCells: 16, minLevel: 4, maxLevel: 12, interior: false },
    camera: { lat: -17.8, lng: 179.2, zoom: 2.2 },
  },
  north_pole: {
    id: "north_pole",
    mode: "cap",
    region: { type: "cap", lat: 90.0, lng: 0.0, radiusKm: 1350 },
    coverer: { maxCells: 24, minLevel: 2, maxLevel: 10, interior: false },
    camera: { lat: 86.0, lng: 20.0, zoom: 1.04 },
  },
  trans_pacific: {
    id: "trans_pacific",
    mode: "cap",
    region: {
      type: "route",
      aLat: 39.9042,
      aLng: 116.4074,
      bLat: 37.7749,
      bLng: -122.4194,
      corridorKm: 240,
    },
    coverer: { maxCells: 24, minLevel: 3, maxLevel: 10, interior: false },
    camera: { lat: 48.0, lng: 176.0, zoom: 1.04 },
  },
  ring_harbor: {
    id: "ring_harbor",
    mode: "polygon",
    region: {
      type: "polygon",
      rings: [
        // Outer CCW shell over East China Sea harbor basin
        [
          [24.5, 118.0],
          [23.8, 129.5],
          [33.2, 132.0],
          [35.4, 121.0],
          [29.8, 117.2],
        ],
        // Inner CW hole punched out of center
        [
          [27.4, 122.2],
          [31.2, 122.8],
          [30.6, 127.6],
          [26.8, 126.8],
        ],
      ],
    },
    coverer: { maxCells: 24, minLevel: 4, maxLevel: 12, interior: false },
    camera: { lat: 29.5, lng: 124.5, zoom: 1.7 },
  },
};

// Convert RFC 7946 [lng, lat] pairs from MoonBit s2_api into [lat, lng] for GlobeRenderer.
function normalizeApiCell(raw) {
  if (!raw) return null;
  const center = Array.isArray(raw.center) && raw.center.length >= 2
    ? [raw.center[1], raw.center[0]]
    : [0, 0];
  const vertices = Array.isArray(raw.vertices)
    ? raw.vertices.map((pt) => [pt[1], pt[0]])
    : [];
  return {
    token: raw.token,
    id_hex: raw.id_hex,
    face: raw.face,
    level: raw.level,
    area_km2: raw.area_km2,
    bits: raw.bits || null,
    edge_neighbors: raw.edge_neighbors || null,
    all_neighbors: raw.all_neighbors || null,
    center,
    vertices,
  };
}

// Honest async adapter for MoonBit WASM-GC (js-string builtins) and JS ESM compiled bridge.
// Never fakes WASM-GC status or fabricates S2 results.
class MoonS2EngineAdapter {
  constructor() {
    this.status = "pending"; // "pending" | "wasm" | "js" | "error"
    this.api = null;
    this.version = "";
    this.errorMessage = "";
  }

  async init() {
    this.status = "pending";
    this.api = null;
    this.version = "";
    this.errorMessage = "";

    // 1. Primary path: compiled MoonBit WASM-GC with js-string builtins.
    try {
      const resp = await fetch("./engine/moons2.wasm", { cache: "no-store" });
      if (resp.ok) {
        const wasmOpts = { builtins: ["js-string"], importedStringConstants: "_" };
        let instance;
        try {
          const streamed = await WebAssembly.instantiateStreaming(resp.clone(), {}, wasmOpts);
          instance = streamed.instance;
        } catch {
          const bytes = await resp.arrayBuffer();
          const loaded = await WebAssembly.instantiate(bytes, {}, wasmOpts);
          instance = loaded.instance;
        }
        const exp = instance && instance.exports;
        if (exp && typeof exp.cover_query === "function" && typeof exp.inspect_point === "function") {
          this.api = exp;
          this.version = typeof exp.version === "function" ? String(exp.version()) : "0.1.0";
          this.status = "wasm";
          return this.status;
        }
      }
    } catch {
      // Browser may not support WASM-GC js-string builtins; fall through honestly to JS ESM.
    }

    // 2. Fallback path: compiled MoonBit JS ESM bridge (honestly labeled "MoonBit JS").
    try {
      const head = await fetch("./engine/moons2.js", { method: "HEAD", cache: "no-store" });
      if (head.ok) {
        const mod = await import(`./engine/moons2.js?v=${Date.now()}`);
        if (mod && typeof mod.cover_query === "function" && typeof mod.inspect_point === "function") {
          this.api = mod;
          this.version = typeof mod.version === "function" ? String(mod.version()) : "0.1.0";
          this.status = "js";
          return this.status;
        }
      }
    } catch (err) {
      this.errorMessage = String(err && err.message ? err.message : err);
      this.status = "error";
      return this.status;
    }

    this.status = "pending";
    return this.status;
  }

  isReady() {
    return (this.status === "wasm" || this.status === "js") && this.api !== null;
  }

  inspectPoint(lat, lng, level) {
    if (!this.isReady()) return null;
    const raw = this.api.inspect_point(lat, lng, level);
    const parsed = typeof raw === "string" ? JSON.parse(raw) : raw;
    if (!parsed || !parsed.ok) return parsed;
    return {
      ...parsed,
      cell: normalizeApiCell(parsed),
    };
  }

  coverRegion(region, opts) {
    if (!this.isReady()) return null;
    const payload = {
      min_level: opts.minLevel,
      max_level: opts.maxLevel,
      level_mod: 1,
      max_cells: opts.maxCells,
      interior: Boolean(opts.interior),
    };
    if (region.type === "cap") {
      payload.mode = "cap";
      payload.lat = region.lat;
      payload.lng = region.lng;
      payload.radius_km = region.radiusKm;
    } else if (region.type === "rect") {
      payload.mode = "rect";
      payload.sw_lat = region.swLat;
      payload.sw_lng = region.swLng;
      payload.ne_lat = region.neLat;
      payload.ne_lng = region.neLng;
    } else if (region.type === "polygon") {
      payload.mode = "polygon";
      payload.rings = region.rings;
      payload.lng_first = false;
    } else if (region.type === "route") {
      payload.mode = "route";
      payload.a_lat = region.aLat;
      payload.a_lng = region.aLng;
      payload.b_lat = region.bLat;
      payload.b_lng = region.bLng;
      payload.corridor_km = region.corridorKm;
    } else {
      return null;
    }

    const raw = this.api.cover_query(JSON.stringify(payload));
    const parsed = typeof raw === "string" ? JSON.parse(raw) : raw;
    if (!parsed || !parsed.ok) return parsed;
    return {
      ...parsed,
      cells: Array.isArray(parsed.cells) ? parsed.cells.map(normalizeApiCell) : [],
    };
  }
}

function cloneRegion(region) {
  return JSON.parse(JSON.stringify(region));
}

function formatArea(areaKm2) {
  if (!Number.isFinite(areaKm2)) return "0 km²";
  if (areaKm2 >= 1e6) return `${(areaKm2 / 1e6).toFixed(2)}M km²`;
  if (areaKm2 >= 1e3) return `${Math.round(areaKm2).toLocaleString("en-US")} km²`;
  if (areaKm2 >= 10) return `${areaKm2.toFixed(1)} km²`;
  return `${areaKm2.toFixed(3)} km²`;
}

function splitCellIdBits(cell) {
  if (cell && cell.bits) {
    return {
      face: cell.bits.face || "000",
      hilbert: cell.bits.hilbert || "",
      sentinel: cell.bits.sentinel || "1",
      zeros: cell.bits.trailing_zeros || "",
    };
  }
  const cleanHex = String((cell && cell.id_hex) || "0").replace(/^0x/i, "").padStart(16, "0");
  const bin = BigInt(`0x${cleanHex}`).toString(2).padStart(64, "0");
  const lvl = Math.max(0, Math.min(30, Number(cell && cell.level) || 0));
  const hilbertEnd = 3 + lvl * 2;
  return {
    face: bin.slice(0, 3),
    hilbert: bin.slice(3, hilbertEnd),
    sentinel: bin.slice(hilbertEnd, hilbertEnd + 1),
    zeros: bin.slice(hilbertEnd + 1),
  };
}

class MoonS2Studio {
  constructor() {
    this.engine = new MoonS2EngineAdapter();

    const params = new URLSearchParams(location.search);
    this.lang = this._initLang(params);
    this.sheet = this._initSheet(params);
    this.projection = params.get("proj") === "2d" ? "2d" : "3d";
    this.presetId = PRESETS[params.get("preset")] ? params.get("preset") : "north_pole";

    const initial = PRESETS[this.presetId];
    this.mode = initial.mode;
    this.region = cloneRegion(initial.region);
    this.coverer = {
      maxCells: this._clampInt(params.get("maxCells"), 1, 64, initial.coverer.maxCells),
      minLevel: this._clampInt(params.get("minLevel"), 0, 20, initial.coverer.minLevel),
      maxLevel: this._clampInt(params.get("maxLevel"), 0, 24, initial.coverer.maxLevel),
      interior: params.get("interior") === "1" ? true : initial.coverer.interior,
    };
    if (this.coverer.minLevel > this.coverer.maxLevel) {
      this.coverer.maxLevel = this.coverer.minLevel;
    }

    this.inspectLevel = 12;
    this.layers = { hilbert: true, cubeFaces: false, coastlines: true };
    this.hilbertPaused = false;

    this.cells = [];
    this.lastResult = null;
    this.hoveredCellIdx = -1;
    this.selectedCellIdx = -1;
    this.probedCell = null;

    this.dom = this._cacheDom();
    this.globe = new GlobeRenderer(this.dom.canvas, {
      onPointerLatLng: (ll) => this._onPointerLatLng(ll),
      onHoverCell: (idx) => this._onHoverCell(idx),
      onClickGlobe: (lat, lng, hitIdx) => this._onClickGlobe(lat, lng, hitIdx),
      onZoomChange: (z) => {
        this.dom.hudZoom.textContent = `${z.toFixed(2)}×`;
      },
    });

    this._applySheet(this.sheet, false);
    this._applyLanguage(this.lang, false);
    this._bindControls();
    this._syncControlsFromState();
    this.globe.setProjection(this.projection);
    this.globe.setLayers(this.layers);
    this.globe.setRegion(this.region);
    this.globe.flyTo(initial.camera.lat, initial.camera.lng, initial.camera.zoom);

    this._exposeHandle();
    this._initEngine();
  }

  _initLang(params) {
    const q = params.get("lang");
    if (q === "zh" || q === "en") return q;
    try {
      const saved = localStorage.getItem("moons2.lang");
      if (saved === "zh" || saved === "en") return saved;
    } catch {
      // Ignore storage failures.
    }
    return navigator.language && navigator.language.toLowerCase().startsWith("zh") ? "zh" : "en";
  }

  _initSheet(params) {
    const q = params.get("sheet");
    if (q === "observatory" || q === "cyanotype" || q === "parchment") return q;
    try {
      const saved = localStorage.getItem("moons2.sheet");
      if (saved === "observatory" || saved === "cyanotype" || saved === "parchment") return saved;
    } catch {
      // Ignore storage failures.
    }
    return "observatory";
  }

  _clampInt(raw, min, max, fallback) {
    if (raw === null || raw === undefined || raw === "") return fallback;
    const n = Number.parseInt(raw, 10);
    if (!Number.isFinite(n)) return fallback;
    return Math.max(min, Math.min(max, n));
  }

  t(key) {
    return (I18N[this.lang] && I18N[this.lang][key]) || I18N.en[key] || key;
  }

  _cacheDom() {
    return {
      canvas: document.getElementById("globe-canvas"),
      engineBadge: document.getElementById("engine-badge"),
      langToggle: document.getElementById("lang-toggle"),
      dockToggle: document.getElementById("dock-toggle"),
      dock: document.getElementById("control-dock"),
      projBtns: Array.from(document.querySelectorAll("[data-proj]")),
      sheetBtns: Array.from(document.querySelectorAll("[data-sheet-btn]")),
      presetBtns: Array.from(document.querySelectorAll("[data-preset]")),
      modeBtns: Array.from(document.querySelectorAll("[data-mode]")),
      hudCoords: document.getElementById("hud-coords"),
      hudZoom: document.getElementById("hud-zoom"),
      btnResetView: document.getElementById("btn-reset-view"),
      btnPauseCurve: document.getElementById("btn-pause-curve"),
      inspectorToken: document.getElementById("inspector-token"),
      inspectorEmpty: document.getElementById("inspector-empty"),
      inspectorMeta: document.getElementById("inspector-meta"),
      inspectorBits: document.getElementById("inspector-bits"),
      metaFace: document.getElementById("meta-face"),
      metaLevel: document.getElementById("meta-level"),
      metaArea: document.getElementById("meta-area"),
      bitsFace: document.getElementById("bits-face"),
      bitsHilbert: document.getElementById("bits-hilbert"),
      bitsSentinel: document.getElementById("bits-sentinel"),
      bitsZero: document.getElementById("bits-zero"),
      capRadiusRow: document.getElementById("cap-radius-row"),
      inputRadius: document.getElementById("input-radius"),
      valRadius: document.getElementById("val-radius"),
      inspectLevelRow: document.getElementById("inspect-level-row"),
      inputInspectLevel: document.getElementById("input-inspect-level"),
      valInspectLevel: document.getElementById("val-inspect-level"),
      polygonActions: document.getElementById("polygon-actions"),
      btnPolyUndo: document.getElementById("btn-poly-undo"),
      btnPolyClear: document.getElementById("btn-poly-clear"),
      inputMaxCells: document.getElementById("input-max-cells"),
      valMaxCells: document.getElementById("val-max-cells"),
      inputMinLevel: document.getElementById("input-min-level"),
      valMinLevel: document.getElementById("val-min-level"),
      inputMaxLevel: document.getElementById("input-max-level"),
      valMaxLevel: document.getElementById("val-max-level"),
      toggleInterior: document.getElementById("toggle-interior"),
      layerHilbert: document.getElementById("layer-hilbert"),
      layerCube: document.getElementById("layer-cube"),
      layerCoast: document.getElementById("layer-coast"),
      statCells: document.getElementById("stat-cells"),
      statRatio: document.getElementById("stat-ratio"),
      statArea: document.getElementById("stat-area"),
      statVerified: document.getElementById("stat-verified"),
      btnExportGeojson: document.getElementById("btn-export-geojson"),
      btnCopyTokens: document.getElementById("btn-copy-tokens"),
      btnReloadEngine: document.getElementById("btn-reload-engine"),
      statusNote: document.getElementById("status-note"),
      coordEditor: document.getElementById("coord-editor"),
      cellList: document.getElementById("cell-list"),
    };
  }

  _bindControls() {
    for (const btn of this.dom.projBtns) {
      btn.addEventListener("click", () => {
        this.projection = btn.dataset.proj;
        this.globe.setProjection(this.projection);
        this._syncControlsFromState();
        this._syncUrl();
      });
    }

    for (const btn of this.dom.sheetBtns) {
      btn.addEventListener("click", () => {
        this._applySheet(btn.dataset.sheetBtn, true);
      });
    }

    this.dom.langToggle.addEventListener("click", () => {
      this._applyLanguage(this.lang === "en" ? "zh" : "en", true);
    });

    const syncMobileDock = () => {
      const mobile = window.matchMedia("(max-width: 60rem)").matches;
      if (!mobile) {
        this.dom.dock.dataset.mobileCollapsed = "false";
      }
    };
    window.addEventListener("resize", syncMobileDock);
    this.dom.dockToggle.addEventListener("click", () => {
      const collapsed = this.dom.dock.dataset.mobileCollapsed === "true";
      this.dom.dock.dataset.mobileCollapsed = collapsed ? "false" : "true";
      this.dom.dockToggle.setAttribute("aria-expanded", collapsed ? "true" : "false");
      this.dom.dockToggle.textContent = collapsed ? this.t("controls.close") : this.t("controls.toggle");
    });

    for (const btn of this.dom.presetBtns) {
      btn.addEventListener("click", () => {
        this.selectPreset(btn.dataset.preset);
      });
    }

    for (const btn of this.dom.modeBtns) {
      btn.addEventListener("click", () => {
        this._setMode(btn.dataset.mode);
      });
    }

    this.dom.inputRadius.addEventListener("input", () => {
      const val = Number(this.dom.inputRadius.value);
      if (this.region.type === "cap") {
        this.region.radiusKm = val;
      } else if (this.region.type === "route") {
        this.region.corridorKm = val;
      }
      this.dom.valRadius.textContent = `${val} km`;
      this.globe.setRegion(this.region);
      this._recomputeCovering();
    });

    this.dom.inputInspectLevel.addEventListener("input", () => {
      this.inspectLevel = Number(this.dom.inputInspectLevel.value);
      this.dom.valInspectLevel.textContent = String(this.inspectLevel);
      if (this.globe.probePoint) {
        this._probePoint(this.globe.probePoint.lat, this.globe.probePoint.lng);
      }
    });

    this.dom.btnPolyUndo.addEventListener("click", () => {
      if (this.region.type === "polygon" && this.region.rings[0] && this.region.rings[0].length > 0) {
        this.region.rings[0].pop();
        this.globe.setRegion(this.region);
        this._recomputeCovering();
      }
    });

    this.dom.btnPolyClear.addEventListener("click", () => {
      if (this.region.type === "polygon") {
        this.region.rings = [[]];
        this.globe.setRegion(this.region);
        this._clearCovering();
      }
    });

    this.dom.inputMaxCells.addEventListener("input", () => {
      this.coverer.maxCells = Number(this.dom.inputMaxCells.value);
      this.dom.valMaxCells.textContent = String(this.coverer.maxCells);
      this._syncUrl();
      this._recomputeCovering();
    });

    this.dom.inputMinLevel.addEventListener("input", () => {
      this.coverer.minLevel = Number(this.dom.inputMinLevel.value);
      if (this.coverer.minLevel > this.coverer.maxLevel) {
        this.coverer.maxLevel = this.coverer.minLevel;
        this.dom.inputMaxLevel.value = String(this.coverer.maxLevel);
        this.dom.valMaxLevel.textContent = String(this.coverer.maxLevel);
      }
      this.dom.valMinLevel.textContent = String(this.coverer.minLevel);
      this._syncUrl();
      this._recomputeCovering();
    });

    this.dom.inputMaxLevel.addEventListener("input", () => {
      this.coverer.maxLevel = Number(this.dom.inputMaxLevel.value);
      if (this.coverer.maxLevel < this.coverer.minLevel) {
        this.coverer.minLevel = this.coverer.maxLevel;
        this.dom.inputMinLevel.value = String(this.coverer.minLevel);
        this.dom.valMinLevel.textContent = String(this.coverer.minLevel);
      }
      this.dom.valMaxLevel.textContent = String(this.coverer.maxLevel);
      this._syncUrl();
      this._recomputeCovering();
    });

    this.dom.toggleInterior.addEventListener("change", () => {
      this.coverer.interior = this.dom.toggleInterior.checked;
      this._syncUrl();
      this._recomputeCovering();
    });

    this.dom.layerHilbert.addEventListener("change", () => {
      this.layers.hilbert = this.dom.layerHilbert.checked;
      this.globe.setLayers(this.layers);
    });
    this.dom.layerCube.addEventListener("change", () => {
      this.layers.cubeFaces = this.dom.layerCube.checked;
      this.globe.setLayers(this.layers);
    });
    this.dom.layerCoast.addEventListener("change", () => {
      this.layers.coastlines = this.dom.layerCoast.checked;
      this.globe.setLayers(this.layers);
    });

    this.dom.btnResetView.addEventListener("click", () => {
      const preset = PRESETS[this.presetId] || PRESETS.north_pole;
      this.globe.resetView(preset.camera.lat, preset.camera.lng, preset.camera.zoom);
    });

    this.dom.btnPauseCurve.addEventListener("click", () => {
      this.hilbertPaused = !this.hilbertPaused;
      this.globe.setHilbertPaused(this.hilbertPaused);
      this.dom.btnPauseCurve.setAttribute("aria-pressed", this.hilbertPaused ? "true" : "false");
      this.dom.btnPauseCurve.textContent = this.hilbertPaused ? this.t("hud.play") : this.t("hud.pause");
    });

    this.dom.inspectorToken.addEventListener("click", () => {
      const cell = this._getActiveInspectedCell();
      if (!cell || !cell.token) return;
      this._copyText(cell.token, this.t("note.tokenCopied"));
    });

    this.dom.btnExportGeojson.addEventListener("click", () => this._exportGeoJson());
    this.dom.btnCopyTokens.addEventListener("click", () => {
      if (!this.cells.length) return;
      this._copyText(this.cells.map((c) => c.token).join("\n"), this.t("note.copied"));
    });
    this.dom.btnReloadEngine.addEventListener("click", () => this._initEngine());
  }

  async _initEngine() {
    await this.engine.init();
    this._renderEngineBadge();
    if (this.engine.isReady()) {
      this.dom.statusNote.textContent = "";
      this._recomputeCovering();
    } else {
      this._clearCovering();
      this.dom.statusNote.textContent = this.t("note.pending");
    }
  }

  _renderEngineBadge() {
    const status = this.engine.status;
    if (status === "wasm") {
      this.dom.engineBadge.dataset.state = "ready";
      this.dom.engineBadge.textContent = this.t("badge.wasm");
    } else if (status === "js") {
      this.dom.engineBadge.dataset.state = "ready";
      this.dom.engineBadge.textContent = this.t("badge.js");
    } else if (status === "error") {
      this.dom.engineBadge.dataset.state = "error";
      this.dom.engineBadge.textContent = this.t("badge.error");
    } else {
      this.dom.engineBadge.dataset.state = "pending";
      this.dom.engineBadge.textContent = this.t("badge.pending");
    }
  }

  selectPreset(presetId) {
    const preset = PRESETS[presetId];
    if (!preset) return;
    this.presetId = presetId;
    this.mode = preset.mode;
    this.region = cloneRegion(preset.region);
    this.coverer = { ...preset.coverer };
    this.probedCell = null;
    this.globe.setProbePoint(NaN, NaN);
    this.globe.setProbedCell(null);
    this.globe.setRegion(this.region);
    this.globe.flyTo(preset.camera.lat, preset.camera.lng, preset.camera.zoom);
    this._syncControlsFromState();
    this._syncUrl();
    this._recomputeCovering();
  }

  _setMode(mode) {
    this.mode = mode;
    if (mode === "cap" && this.region.type !== "cap" && this.region.type !== "route") {
      const center = this._currentRegionCenter();
      this.region = { type: "cap", lat: center[0], lng: center[1], radiusKm: 120 };
    } else if (mode === "rect" && this.region.type !== "rect") {
      const [cLat, cLng] = this._currentRegionCenter();
      this.region = {
        type: "rect",
        swLat: Math.max(-85, cLat - 4),
        swLng: cLng - 6,
        neLat: Math.min(85, cLat + 4),
        neLng: cLng + 6,
      };
    } else if (mode === "polygon" && this.region.type !== "polygon") {
      const [cLat, cLng] = this._currentRegionCenter();
      this.region = {
        type: "polygon",
        rings: [
          [
            [cLat - 3, cLng - 4],
            [cLat - 3, cLng + 4],
            [cLat + 4, cLng + 3],
            [cLat + 3, cLng - 4],
          ],
        ],
      };
    }
    this.globe.setRegion(this.region);
    this.dom.canvas.classList.toggle("is-picking", mode === "inspect" || mode === "polygon");
    this._syncControlsFromState();
    if (mode === "inspect") {
      this.dom.statusNote.textContent = this.t("note.clickInspect");
    } else if (mode === "polygon") {
      this.dom.statusNote.textContent = this.t("note.clickPolygon");
    } else if (mode === "cap") {
      this.dom.statusNote.textContent = this.t("note.clickCap");
    } else {
      this.dom.statusNote.textContent = this.engine.isReady() ? "" : this.t("note.pending");
    }
    this._recomputeCovering();
  }

  _currentRegionCenter() {
    if (this.region.type === "cap") return [this.region.lat, this.region.lng];
    if (this.region.type === "rect") {
      return [(this.region.swLat + this.region.neLat) / 2, this.region.swLng];
    }
    if (this.region.type === "route") return [this.region.aLat, this.region.aLng];
    if (this.region.type === "polygon" && this.region.rings[0] && this.region.rings[0].length) {
      return this.region.rings[0][0];
    }
    return [39.9042, 116.4074];
  }

  _applySheet(sheet, persist) {
    if (sheet !== "observatory" && sheet !== "cyanotype" && sheet !== "parchment") return;
    this.sheet = sheet;
    document.documentElement.dataset.sheet = sheet;
    for (const btn of this.dom.sheetBtns) {
      btn.setAttribute("aria-pressed", btn.dataset.sheetBtn === sheet ? "true" : "false");
    }
    if (this.globe) this.globe.refreshPalette();
    if (persist) {
      try {
        localStorage.setItem("moons2.sheet", sheet);
      } catch {
        // Ignore storage failures.
      }
      this._syncUrl();
    }
  }

  _applyLanguage(lang, persist) {
    this.lang = lang === "zh" ? "zh" : "en";
    document.documentElement.lang = this.lang === "zh" ? "zh-CN" : "en";
    document.title = this.t("doc.title");

    for (const el of document.querySelectorAll("[data-i18n]")) {
      const key = el.dataset.i18n;
      el.textContent = this.t(key);
    }
    for (const el of document.querySelectorAll("[data-i18n-aria]")) {
      const key = el.dataset.i18nAria;
      el.setAttribute("aria-label", this.t(key));
    }

    this.dom.langToggle.textContent = this.t("lang.switch");
    this.dom.btnPauseCurve.textContent = this.hilbertPaused ? this.t("hud.play") : this.t("hud.pause");
    const radiusLabel = document.querySelector('label[for="input-radius"]');
    if (radiusLabel) {
      radiusLabel.textContent = this.region.type === "route" ? this.t("param.corridor") : this.t("param.radius");
    }
    this._renderEngineBadge();
    this._renderSummary();
    this._renderInspector();
    this._renderCoordEditor();
    this._renderCellList();

    if (persist) {
      try {
        localStorage.setItem("moons2.lang", this.lang);
      } catch {
        // Ignore storage failures.
      }
      this._syncUrl();
    }
  }

  _syncControlsFromState() {
    for (const btn of this.dom.projBtns) {
      btn.setAttribute("aria-pressed", btn.dataset.proj === this.projection ? "true" : "false");
    }
    for (const btn of this.dom.presetBtns) {
      btn.setAttribute("aria-pressed", btn.dataset.preset === this.presetId ? "true" : "false");
    }
    for (const btn of this.dom.modeBtns) {
      btn.setAttribute("aria-pressed", btn.dataset.mode === this.mode ? "true" : "false");
    }

    const showRadius = this.mode === "cap" && (this.region.type === "cap" || this.region.type === "route");
    this.dom.capRadiusRow.hidden = !showRadius;
    if (showRadius) {
      const val = this.region.type === "route" ? this.region.corridorKm : this.region.radiusKm;
      const radiusLabel = document.querySelector('label[for="input-radius"]');
      if (radiusLabel) {
        radiusLabel.textContent = this.region.type === "route" ? this.t("param.corridor") : this.t("param.radius");
      }
      this.dom.inputRadius.value = String(val);
      this.dom.valRadius.textContent = `${val} km`;
    }

    this.dom.inspectLevelRow.hidden = this.mode !== "inspect";
    this.dom.polygonActions.hidden = this.mode !== "polygon";

    this.dom.inputMaxCells.value = String(this.coverer.maxCells);
    this.dom.valMaxCells.textContent = String(this.coverer.maxCells);
    this.dom.inputMinLevel.value = String(this.coverer.minLevel);
    this.dom.valMinLevel.textContent = String(this.coverer.minLevel);
    this.dom.inputMaxLevel.value = String(this.coverer.maxLevel);
    this.dom.valMaxLevel.textContent = String(this.coverer.maxLevel);
    this.dom.toggleInterior.checked = this.coverer.interior;

    this.dom.layerHilbert.checked = this.layers.hilbert;
    this.dom.layerCube.checked = this.layers.cubeFaces;
    this.dom.layerCoast.checked = this.layers.coastlines;

    const [cLat, cLng] = this._currentRegionCenter();
    this.dom.hudCoords.textContent = `${cLat.toFixed(4)}°, ${cLng.toFixed(4)}°`;

    this._renderCoordEditor();
  }

  _renderCoordEditor() {
    const container = this.dom.coordEditor;
    container.innerHTML = "";
    const addField = (id, labelKey, value, min, max, onChange) => {
      const wrap = document.createElement("div");
      wrap.className = "field-group";
      const label = document.createElement("label");
      label.setAttribute("for", id);
      label.textContent = this.t(labelKey);
      const input = document.createElement("input");
      input.id = id;
      input.type = "number";
      input.step = "0.01";
      input.min = String(min);
      input.max = String(max);
      input.value = Number(value).toFixed(4);
      input.className = "num-input";
      input.addEventListener("change", () => {
        const parsed = Number.parseFloat(input.value);
        if (Number.isFinite(parsed)) {
          onChange(Math.max(min, Math.min(max, parsed)));
          this.globe.setRegion(this.region);
          this._recomputeCovering();
        }
      });
      wrap.append(label, input);
      container.append(wrap);
    };

    if (this.region.type === "cap") {
      addField("coord-lat", "field.lat", this.region.lat, -90, 90, (v) => { this.region.lat = v; });
      addField("coord-lng", "field.lng", this.region.lng, -180, 180, (v) => { this.region.lng = v; });
    } else if (this.region.type === "rect") {
      addField("coord-sw-lat", "field.swLat", this.region.swLat, -90, 90, (v) => { this.region.swLat = v; });
      addField("coord-sw-lng", "field.swLng", this.region.swLng, -180, 180, (v) => { this.region.swLng = v; });
      addField("coord-ne-lat", "field.neLat", this.region.neLat, -90, 90, (v) => { this.region.neLat = v; });
      addField("coord-ne-lng", "field.neLng", this.region.neLng, -180, 180, (v) => { this.region.neLng = v; });
    }
  }

  _recomputeCovering() {
    if (!this.engine.isReady()) {
      this._clearCovering();
      return;
    }
    const t0 = performance.now();
    try {
      const res = this.engine.coverRegion(this.region, this.coverer);
      const elapsed = performance.now() - t0;
      if (res && res.ok && Array.isArray(res.cells)) {
        this.cells = res.cells;
        this.lastResult = {
          ...res,
          elapsedMs: elapsed,
        };
        this.hoveredCellIdx = -1;
        this.selectedCellIdx = this.cells.length ? 0 : -1;
        this.globe.setCells(this.cells);
        this.globe.setSelectedCellIndex(this.selectedCellIdx);
      } else {
        if (res && res.error) {
          this.dom.statusNote.textContent = res.error;
        }
        this._clearCovering();
        return;
      }
    } catch (err) {
      this.dom.statusNote.textContent = String(err && err.message ? err.message : err);
      this._clearCovering();
      return;
    }
    this._renderSummary();
    this._renderInspector();
    this._renderCellList();
  }

  _clearCovering() {
    this.cells = [];
    this.lastResult = null;
    this.hoveredCellIdx = -1;
    this.selectedCellIdx = -1;
    this.globe.setCells([]);
    this._renderSummary();
    this._renderInspector();
    this._renderCellList();
  }

  _probePoint(lat, lng) {
    this.globe.setProbePoint(lat, lng);
    if (!this.engine.isReady()) {
      this.probedCell = null;
      this.globe.setProbedCell(null);
      this._renderInspector();
      return null;
    }
    const res = this.engine.inspectPoint(lat, lng, this.inspectLevel);
    if (res && res.ok && res.cell) {
      this.probedCell = res.cell;
      this.selectedCellIdx = -1;
      this.globe.setSelectedCellIndex(-1);
      this.globe.setProbedCell(res.cell);
      this._renderInspector();
      return res.cell;
    }
    return null;
  }

  _onPointerLatLng(ll) {
    if (!ll) return;
    this.dom.hudCoords.textContent = `${ll[0].toFixed(4)}°, ${ll[1].toFixed(4)}°`;
  }

  _onHoverCell(idx) {
    this.hoveredCellIdx = idx;
    this._renderInspector();
  }

  _onClickGlobe(lat, lng, hitIdx) {
    this.dom.hudCoords.textContent = `${lat.toFixed(4)}°, ${lng.toFixed(4)}°`;
    if (this.mode === "inspect") {
      this._probePoint(lat, lng);
      return;
    }
    if (hitIdx >= 0) {
      this.selectedCellIdx = hitIdx;
      this.probedCell = null;
      this.globe.setProbedCell(null);
      this.globe.setSelectedCellIndex(hitIdx);
      this._renderInspector();
      this._renderCellList();
      return;
    }
    if (this.mode === "cap" && this.region.type === "cap") {
      this.region.lat = Number(lat.toFixed(4));
      this.region.lng = Number(lng.toFixed(4));
      this.globe.setRegion(this.region);
      this._renderCoordEditor();
      this._recomputeCovering();
    } else if (this.mode === "polygon" && this.region.type === "polygon") {
      if (!this.region.rings.length) this.region.rings = [[]];
      this.region.rings[0].push([Number(lat.toFixed(4)), Number(lng.toFixed(4))]);
      this.globe.setRegion(this.region);
      if (this.region.rings[0].length >= 3) {
        this._recomputeCovering();
      }
    }
  }

  _getActiveInspectedCell() {
    if (this.hoveredCellIdx >= 0 && this.cells[this.hoveredCellIdx]) {
      return this.cells[this.hoveredCellIdx];
    }
    if (this.selectedCellIdx >= 0 && this.cells[this.selectedCellIdx]) {
      return this.cells[this.selectedCellIdx];
    }
    return this.probedCell;
  }

  _renderSummary() {
    const pending = this.t("summary.pending");
    if (!this.engine.isReady()) {
      this.dom.statCells.textContent = pending;
      this.dom.statRatio.textContent = pending;
      this.dom.statArea.textContent = pending;
      this.dom.statVerified.textContent = pending;
      this.dom.statVerified.removeAttribute("data-verified");
      this.dom.btnCopyTokens.disabled = true;
      return;
    }
    if (!this.lastResult || !this.cells.length) {
      this.dom.statCells.textContent = "0";
      this.dom.statRatio.textContent = "0.00×";
      this.dom.statArea.textContent = "0 km²";
      const ok = this.lastResult ? Boolean(this.lastResult.containment_verified) : false;
      this.dom.statVerified.textContent = this.lastResult
        ? (ok ? this.t("summary.pass") : this.t("summary.fail"))
        : pending;
      this.dom.statVerified.dataset.verified = ok ? "true" : "false";
      this.dom.btnCopyTokens.disabled = true;
      return;
    }
    let minL = 30;
    let maxL = 0;
    let totalArea = 0;
    for (const c of this.cells) {
      if (c.level < minL) minL = c.level;
      if (c.level > maxL) maxL = c.level;
      totalArea += Number(c.area_km2) || 0;
    }
    const levelSpan = minL === maxL ? `L${minL}` : `L${minL}..L${maxL}`;
    const ratio = Number.isFinite(this.lastResult.cover_ratio) ? this.lastResult.cover_ratio : 0;
    const verified = Boolean(this.lastResult.containment_verified);
    const ms = Number.isFinite(this.lastResult.elapsedMs) ? this.lastResult.elapsedMs : 0;

    this.dom.statCells.textContent = `${this.cells.length} (${levelSpan})`;
    this.dom.statRatio.textContent = `${ratio.toFixed(2)}×`;
    this.dom.statArea.textContent = formatArea(this.lastResult.total_area_km2 || totalArea);
    this.dom.statVerified.textContent = `${verified ? this.t("summary.pass") : this.t("summary.fail")} ${ms.toFixed(1)}ms`;
    this.dom.statVerified.dataset.verified = verified ? "true" : "false";
    this.dom.btnCopyTokens.disabled = false;
  }

  _renderInspector() {
    const cell = this._getActiveInspectedCell();
    if (!cell) {
      this.dom.inspectorToken.textContent = this.t("inspector.none");
      this.dom.inspectorToken.disabled = true;
      this.dom.inspectorEmpty.hidden = false;
      this.dom.inspectorEmpty.textContent = this.engine.isReady()
        ? this.t("inspector.hoverHint")
        : this.t("inspector.pending");
      this.dom.inspectorMeta.hidden = true;
      this.dom.inspectorBits.hidden = true;
      return;
    }

    this.dom.inspectorToken.textContent = cell.token || cell.id_hex;
    this.dom.inspectorToken.disabled = false;
    this.dom.inspectorEmpty.hidden = true;
    this.dom.inspectorMeta.hidden = false;
    this.dom.inspectorBits.hidden = false;

    this.dom.metaFace.textContent = `F${cell.face}`;
    this.dom.metaLevel.textContent = `L${cell.level}`;
    this.dom.metaArea.textContent = formatArea(cell.area_km2);

    const bits = splitCellIdBits(cell);
    this.dom.bitsFace.textContent = bits.face;
    this.dom.bitsHilbert.textContent = bits.hilbert || "0";
    this.dom.bitsHilbert.hidden = bits.hilbert.length === 0;
    this.dom.bitsSentinel.textContent = bits.sentinel;
    this.dom.bitsZero.textContent = bits.zeros.length > 12 ? `${bits.zeros.slice(0, 8)}…(${bits.zeros.length})` : bits.zeros;
    this.dom.bitsZero.hidden = bits.zeros.length === 0;
  }

  _renderCellList() {
    const ul = this.dom.cellList;
    ul.innerHTML = "";
    if (!this.cells.length) {
      const li = document.createElement("li");
      li.className = "cell-list-empty";
      li.textContent = this.t("list.empty");
      ul.append(li);
      return;
    }
    this.cells.forEach((cell, idx) => {
      const li = document.createElement("li");
      const btn = document.createElement("button");
      btn.type = "button";
      btn.className = "cell-list-btn";
      if (idx === this.selectedCellIdx) btn.setAttribute("aria-current", "true");
      const left = document.createElement("span");
      left.textContent = cell.token;
      const right = document.createElement("span");
      right.textContent = `F${cell.face} L${cell.level}`;
      btn.append(left, right);
      btn.addEventListener("click", () => {
        this.selectedCellIdx = idx;
        this.probedCell = null;
        this.globe.setProbedCell(null);
        this.globe.setSelectedCellIndex(idx);
        if (cell.center) {
          this.globe.flyTo(cell.center[0], cell.center[1], Math.max(this.globe.camera.zoom, 2.0));
        }
        this._renderInspector();
        this._renderCellList();
      });
      li.append(btn);
      ul.append(li);
    });
  }

  _buildGeoJson() {
    // Prefer authentic RFC 7946 GeoJSON emitted directly by MoonBit s2_geojson.mbt.
    if (this.lastResult && this.lastResult.geojson && this.lastResult.geojson.type === "FeatureCollection") {
      return this.lastResult.geojson;
    }
    const features = [];
    if (this.region.type === "cap") {
      const { ringLatLng } = sampleCapBoundary(this.region.lat, this.region.lng, this.region.radiusKm, 96);
      const coords = ringLatLng.map(([lat, lng]) => [lng, lat]);
      coords.push(coords[0]);
      features.push({
        type: "Feature",
        properties: { kind: "query_cap", lat: this.region.lat, lng: this.region.lng, radius_km: this.region.radiusKm },
        geometry: { type: "Polygon", coordinates: [coords] },
      });
    } else if (this.region.type === "rect") {
      const { swLat, swLng, neLat, neLng } = this.region;
      const parts = swLng <= neLng ? [[swLng, neLng]] : [[swLng, 180], [-180, neLng]];
      const polys = parts.map(([lo, hi]) => [[[lo, swLat], [hi, swLat], [hi, neLat], [lo, neLat], [lo, swLat]]]);
      features.push({
        type: "Feature",
        properties: { kind: "query_rect", sw_lat: swLat, sw_lng: swLng, ne_lat: neLat, ne_lng: neLng },
        geometry: polys.length === 1
          ? { type: "Polygon", coordinates: polys[0] }
          : { type: "MultiPolygon", coordinates: polys },
      });
    } else if (this.region.type === "route") {
      const geom = sampleRouteGeometry(
        this.region.aLat,
        this.region.aLng,
        this.region.bLat,
        this.region.bLng,
        this.region.corridorKm,
        64
      );
      features.push({
        type: "Feature",
        properties: { kind: "query_route", corridor_km: this.region.corridorKm },
        geometry: { type: "LineString", coordinates: geom.arcLatLng.map(([lat, lng]) => [lng, lat]) },
      });
    }
    return { type: "FeatureCollection", features };
  }

  _exportGeoJson() {
    const fc = this._buildGeoJson();
    const blob = new Blob([JSON.stringify(fc, null, 2)], { type: "application/geo+json" });
    const url = URL.createObjectURL(blob);
    const a = document.createElement("a");
    a.href = url;
    a.download = `moons2-${this.presetId}.geojson`;
    document.body.append(a);
    a.click();
    a.remove();
    URL.revokeObjectURL(url);
    this.dom.statusNote.textContent = this.t("note.exported");
  }

  async _copyText(text, successMsg) {
    try {
      await navigator.clipboard.writeText(text);
      this.dom.statusNote.textContent = successMsg;
    } catch {
      this.dom.statusNote.textContent = text;
    }
  }

  _syncUrl() {
    try {
      const params = new URLSearchParams();
      params.set("preset", this.presetId);
      params.set("proj", this.projection);
      params.set("sheet", this.sheet);
      params.set("lang", this.lang);
      params.set("maxCells", String(this.coverer.maxCells));
      params.set("minLevel", String(this.coverer.minLevel));
      params.set("maxLevel", String(this.coverer.maxLevel));
      if (this.coverer.interior) params.set("interior", "1");
      history.replaceState(null, "", `?${params.toString()}`);
    } catch {
      // Ignore history restrictions under file://
    }
  }

  _exposeHandle() {
    window.__MOONS2_STUDIO__ = {
      getState: () => ({
        engineStatus: this.engine.status,
        engineVersion: this.engine.version,
        presetId: this.presetId,
        projection: this.projection,
        sheet: this.sheet,
        lang: this.lang,
        mode: this.mode,
        cellCount: this.cells.length,
        containmentVerified: this.lastResult ? Boolean(this.lastResult.containment_verified) : null,
        coverRatio: this.lastResult ? this.lastResult.cover_ratio : null,
        coverer: { ...this.coverer },
      }),
      getInspectedCell: () => this._getActiveInspectedCell(),
      getGeoJson: () => this._buildGeoJson(),
      probePoint: (lat, lng, level) => {
        if (Number.isFinite(level)) {
          this.inspectLevel = Math.max(0, Math.min(30, level));
          this.dom.inputInspectLevel.value = String(this.inspectLevel);
          this.dom.valInspectLevel.textContent = String(this.inspectLevel);
        }
        return this._probePoint(lat, lng);
      },
      selectPreset: (id) => this.selectPreset(id),
      setProjection: (proj) => {
        this.projection = proj === "2d" ? "2d" : "3d";
        this.globe.setProjection(this.projection);
        this._syncControlsFromState();
      },
      setSheet: (s) => this._applySheet(s, false),
      setLang: (l) => this._applyLanguage(l, false),
      setLayers: (layers) => {
        Object.assign(this.layers, layers);
        this.globe.setLayers(this.layers);
        this._syncControlsFromState();
      },
      reconnectEngine: () => this._initEngine(),
    };
  }
}

window.addEventListener("DOMContentLoaded", () => {
  new MoonS2Studio();
});
