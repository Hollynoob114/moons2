// Shared MoonBit engine client for Home, Index Lab, and Geometry Lab.
// Loads ./engine/moons2.wasm (preferred) with fallback to ./engine/moons2.js.
// Validate the ABI exports and run the self-tests before marking the engine ready.

export class MoonS2Client {
  constructor() {
    this.status = "loading"; // "loading" | "wasm" | "js" | "pending" | "error"
    this.api = null;
    this.version = "";
    this.error = "";
    this._gen = 0;
    this._jsRetry = 0;
  }

  _selfTest(exp) {
    if (
      !exp ||
      typeof exp.version !== "function" ||
      typeof exp.inspect_point !== "function" ||
      typeof exp.cover_query !== "function" ||
      typeof exp.shape_query !== "function"
    ) {
      throw new Error("Engine missing required exports");
    }
    const ver = String(exp.version() || "").trim();
    if (!ver) throw new Error("Empty engine version");
    const check = JSON.parse(
      exp.shape_query(
        JSON.stringify({
          cell_level: 12,
          shapes: [{ type: "point", coordinates: [113.321, 23.123] }],
          queries: [{ type: "closest_edge", coordinates: [113.321, 23.123] }],
        })
      )
    );
    if (!check || check.ok !== true || check.shape_count !== 1) {
      throw new Error("shape_query self-test failed");
    }
    return ver;
  }

  async init() {
    const gen = ++this._gen;
    this.status = "loading";
    this.api = null;
    this.version = "";
    this.error = "";

    let wasmAbsent = false;
    let wasmErr = "";

    try {
      const resp = await fetch("./engine/moons2.wasm", { cache: "no-store" });
      if (gen !== this._gen) return { stale: true };
      if (resp.status === 404) {
        wasmAbsent = true;
      } else if (!resp.ok) {
        wasmErr = `WASM HTTP ${resp.status}`;
      } else {
        const opts = { builtins: ["js-string"], importedStringConstants: "_" };
        let instance;
        try {
          instance = (await WebAssembly.instantiateStreaming(resp.clone(), {}, opts)).instance;
        } catch {
          instance = (await WebAssembly.instantiate(await resp.arrayBuffer(), {}, opts)).instance;
        }
        if (gen !== this._gen) return { stale: true };
        this.version = this._selfTest(instance.exports);
        this.api = instance.exports;
        this.status = "wasm";
        return { stale: false, status: "wasm", version: this.version };
      }
    } catch (err) {
      if (gen !== this._gen) return { stale: true };
      wasmErr = String(err?.message || err);
    }

    let jsAbsent = false;
    let jsErr = "";
    const spec = this._jsRetry > 0 ? `../engine/moons2.js?retry=${this._jsRetry}` : "../engine/moons2.js";
    try {
      const mod = await import(spec);
      if (gen !== this._gen) return { stale: true };
      this.version = this._selfTest(mod);
      this.api = mod;
      this.status = "js";
      return { stale: false, status: "js", version: this.version };
    } catch (err) {
      if (gen !== this._gen) return { stale: true };
      this._jsRetry += 1;
      try {
        const probe = await fetch("./engine/moons2.js", { cache: "no-store" });
        if (probe.status === 404) jsAbsent = true;
        else jsErr = String(err?.message || err);
      } catch {
        jsErr = String(err?.message || err);
      }
    }

    if (gen !== this._gen) return { stale: true };
    if (wasmAbsent && jsAbsent) {
      this.status = "pending";
      return { stale: false, status: "pending" };
    }
    this.status = "error";
    this.error = [wasmErr, jsErr].filter(Boolean).join("; ") || "Engine init failed";
    return { stale: false, status: "error", error: this.error };
  }

  isReady() {
    return (this.status === "wasm" || this.status === "js") && this.api !== null;
  }

  hasPolylineQuery() {
    return this.isReady() && typeof this.api.polyline_query === "function";
  }

  hasPolygonBoolean() {
    return this.isReady() && typeof this.api.polygon_boolean === "function";
  }

  shapeQuery(payload) {
    if (!this.isReady()) return { ok: false, error_code: "EngineNotReady", error: "Engine not ready" };
    const t0 = performance.now();
    try {
      const raw = this.api.shape_query(typeof payload === "string" ? payload : JSON.stringify(payload));
      const elapsedMs = performance.now() - t0;
      const parsed = JSON.parse(raw);
      return { ...parsed, _elapsedMs: elapsedMs };
    } catch (err) {
      return { ok: false, error_code: "EngineError", error: String(err?.message || err), _elapsedMs: performance.now() - t0 };
    }
  }

  polylineQuery(payload) {
    if (!this.isReady()) return { ok: false, error_code: "EngineNotReady", error: "Engine not ready" };
    if (typeof this.api.polyline_query !== "function") {
      return { ok: false, error_code: "UnsupportedEngine", error: "This engine does not support polyline_query" };
    }
    const t0 = performance.now();
    try {
      const raw = this.api.polyline_query(typeof payload === "string" ? payload : JSON.stringify(payload));
      const elapsedMs = performance.now() - t0;
      return { ...JSON.parse(raw), _elapsedMs: elapsedMs };
    } catch (err) {
      return { ok: false, error_code: "EngineError", error: String(err?.message || err), _elapsedMs: performance.now() - t0 };
    }
  }

  polygonBoolean(payload) {
    if (!this.isReady()) return { ok: false, error_code: "EngineNotReady", error: "Engine not ready" };
    if (typeof this.api.polygon_boolean !== "function") {
      return { ok: false, error_code: "UnsupportedEngine", error: "This engine does not support polygon_boolean" };
    }
    const t0 = performance.now();
    try {
      const raw = this.api.polygon_boolean(typeof payload === "string" ? payload : JSON.stringify(payload));
      const elapsedMs = performance.now() - t0;
      return { ...JSON.parse(raw), _elapsedMs: elapsedMs };
    } catch (err) {
      return { ok: false, error_code: "EngineError", error: String(err?.message || err), _elapsedMs: performance.now() - t0 };
    }
  }

  coverQuery(payload) {
    if (!this.isReady()) return { ok: false, error_code: "EngineNotReady", error: "Engine not ready" };
    const t0 = performance.now();
    try {
      const raw = this.api.cover_query(typeof payload === "string" ? payload : JSON.stringify(payload));
      const elapsedMs = performance.now() - t0;
      const parsed = JSON.parse(raw);
      return { ...parsed, _elapsedMs: elapsedMs };
    } catch (err) {
      return { ok: false, error_code: "EngineError", error: String(err?.message || err), _elapsedMs: performance.now() - t0 };
    }
  }

  inspectPoint(lat, lng, level) {
    if (!this.isReady()) return { ok: false, error_code: "EngineNotReady", error: "Engine not ready" };
    try {
      const raw = this.api.inspect_point(lat, lng, level);
      return JSON.parse(raw);
    } catch (err) {
      return { ok: false, error_code: "EngineError", error: String(err?.message || err) };
    }
  }
}
