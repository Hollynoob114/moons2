# MoonS2 (`hollynoob114/moons2`)

<p>
  <a href="./README.md">English</a> | <strong>简体中文</strong>
</p>

**纯 MoonBit 净室实现的 Google S2 球面几何引擎 — 64 位 `S²` 希尔伯特单元索引、精确二进分数 + 简单性模拟（SoS）球面谓词、优先队列 `S2RegionCoverer`、RFC 7946 GeoJSON 读写，以及 164 KiB WebAssembly GC 实时 3D 地球仪工作台。**

![MoonS2 3D 球面几何观测台 — 青蓝图主题（北京至旧金山跨太平洋大圆航线 S2 覆盖）](./docs/studio-zh.png)

---

## 为什么构建 MoonS2？

传统平面 GIS 引擎在南北极点会产生奇点畸变，跨越 `±180°` 国际日期变更线时容易撕裂，且在不同纬度上面积严重失真。Google S2 将单位球面 `S²` 投影至正立方体六面，并用一条统一的 64 位希尔伯特空间填充曲线对地球上任意尺度区域进行分层索引。

**MoonS2** 以 **零外部依赖**（仅使用标准库 `moonbitlang/core`）在 **MoonBit 1.0** 中完整净室实现了 S2 球面几何内核，全目标（`wasm-gc` / `js` / `wasm` / `native`）零警告通过编译与测试：

1. **64 位希尔伯特 `S2CellId`（`UInt64`）**：3 位立方体面号（`0..5`）+ 至多 60 位希尔伯特位置码（`L0..L30`，叶单元精度可达亚平方厘米级）+ 哨兵最低有效位 `1`；内置 4 位希尔伯特查表、规范十六进制 Token（`to_token` / 严格校验 `from_token`）、防溢出环形步进（`advance_wrap`），以及跨面邻域查询（`edge_neighbors` / `vertex_neighbors` / `all_neighbors`，精确处理立方体 8 个顶角的 7 邻域拓扑）。
2. **精确二次投影与单元度量**：精确实现二次投影 `st_to_uv`（`s ≥ 0.5` 时为 `(1/3)·(4s² - 1)`，`s < 0.5` 时为 `(1/3)·(1 - 4(1 - s)²)`）与逆投影 `uv_to_st`、六面右手正交标架、官方面积/边长/对角线层级度量，以及免三角函数的弦角运算 `S1ChordAngle`。
3. **三阶段精确球面谓词**：快速浮点初筛（`3.6548 · DBL_EPSILON`）→ 精确任意精度二进分数 `BigInt` 3×3 行列式 → 13 项确定性 **Simulation of Simplicity (SoS)** 符号打破平局；完整提供 `robust_cross_prod`、`crossing_sign`、`get_intersection` 及 L'Huilier + Girard 混合球面三角形面积计算。
4. **跨日界线与极点安全的球面区域（`S2Region`）**：
   - `S2Cap`：球面圆冠，支持 `r² ≥ 2` 超半球大冠的对跖补集包含判定
   - `S2LatLngRect`：原生支持跨越 `±180°` 的反向经度区间（`S1Interval` 上 `lo > hi`）
   - `S2Loop` 与 `S2Polygon`：严格拒绝重复顶点、对跖边与自相交环；基于 `S2Point::origin()` 奇偶性支持极区多边形与多层外壳/内孔/岛屿嵌套
   - `S2CellUnion`：规范化 `normalize`（排序 + 去重包含 + 递归 4 兄弟合并 `(a ^ b ^ c) == d`）及精确并/交/差集合运算
5. **最优优先 `S2RegionCoverer` 与 RFC 7946 GeoJSON**：完整实现 Google S2 优先队列区域覆盖器，支持 `min_level`、`max_level`、`level_mod`、`max_cells`、外部覆盖、纯内部覆盖（`get_interior_covering`）与大圆航线走廊覆盖（`cover_polyline`），并提供自动切分日界线的 GeoJSON 导出/解析以及单次往返 JSON API（`api_inspect_point`、`api_cover_query`）。
6. **Cartographic Observatory 3D 地球仪工作台（`web/`）**：完全离线、零外部 CDN 的高 DPI 3D 正射地球仪与跨日界线无撕裂 2D 等距圆柱地图，由 `web/engine/moons2.wasm`（`WASM-GC`）实时驱动；支持 **观测夜 / 青蓝图 / 羊皮卷** 三套制图主题、6 大 S2 特色预设（北京 80 km、谷歌总部 10 km、斐济 `±180°`、北极点、京旧大圆航线、带孔海湾）、希尔伯特曲线动画、立方体六面边界、64 位 `S2CellId` 二进制位检视器、一键中英切换与 RFC 7946 GeoJSON 导出。

---

## 核心架构

| 文件 / 包 | 职责 | 核心算法与数学保证 |
| :--- | :--- | :--- |
| `types.mbt` | 公共类型契约与 `S2Region` trait | `S1Angle`、`S1ChordAngle`、`R1Interval`、`S1Interval`、`S2Point`、`S2LatLng`、`S2CellId`、`S2Cell`、`S2Cap`、`S2LatLngRect`、`S2Loop`、`S2Polygon`、`S2CellUnion`、`CovererOptions`、`S2Error` |
| `s1.mbt` | 1D 角度与圆周区间 | 免三角函数 `S1ChordAngle`，精确跨日界线 `S1Interval`（全圆 `[-π, +π]`、空集 `[+π, -π]`） |
| `s2_point.mbt`, `s2_latlng.mbt` | 单位球面点与经纬度 | 次正规/溢出安全 `normalize`、精确 Haversine 球面距离、IEEE `[-π, +π]` 规范化 |
| `s2_proj.mbt` | 二次立方体球面投影 | `st_to_uv` / `uv_to_st`、六面标架（`face_uv_to_xyz`、`get_u_norm`、`get_v_norm`）、官方层级度量 |
| `s2_cell_id.mbt`, `s2_cell.mbt` | 64 位希尔伯特索引与单元几何 | 4 位查表、严格 `from_token`、跨面 `all_neighbors`（顶角精确 7 邻域）、面标架精确距离 |
| `s2_predicates.mbt` | 精确球面几何谓词 | 三阶段初筛 → 二进 `BigInt` 3×3 行列式 → 13 项 SoS、`robust_cross_prod`、L'Huilier + Girard 面积 |
| `s2_cap.mbt`, `s2_rect.mbt` | 球冠与跨日界线矩形 | `r² ≥ 2` 对跖排除、精确球面矩形面积 `Δλ · |sin φ₂ - sin φ₁|` |
| `s2_loop.mbt`, `s2_polygon.mbt` | 球面环与带孔多边形 | `S2Point::origin()` 极点安全奇偶判定、自交检查、外壳/内孔/岛屿嵌套森林 |
| `s2_cell_union.mbt`, `s2_coverer.mbt` | 单元并集与优先队列覆盖器 | 递归 4 兄弟合并、最优优先 S2 堆调度、纯内部覆盖与大圆走廊覆盖 |
| `s2_geojson.mbt`, `s2_api.mbt` | RFC 7946 GeoJSON 与工作台 API | 自动切分日界线 GeoJSON 读写、`api_inspect_point`、`api_cover_query`（含 `containment_verified`） |
| `bridge/` | 跨语言导出库（`wasm-gc` / `js`） | 基于 `use-js-builtin-string` 的 `#export_name` 导出，编译生成 `web/engine/moons2.wasm`（`164.4 KiB`） |
| `cmd/main/` | 可运行 CLI 演示程序 | 演示 Token 编解码、顶角 7 邻域、斐济 `±180°` 覆盖、北京球冠覆盖与 GeoJSON 导出 |
| `web/` | **MoonS2 3D 球面几何观测台** | 离线 3D/2D 画布、三套制图主题、64 位位检视器、一键 `中文 / EN` 切换、GeoJSON 导出 |

---

## WASM-GC 实测性能

在 **Node v24.19.0 / AMD Ryzen 9 7940H** 上通过 `node scripts/bench.mjs` 直接测试 `web/engine/moons2.wasm`（**164.4 KiB** / 168,313 字节 release WASM-GC 产物，经 30 次全局 V8 JIT 预热 + 12 次单用例预热 + 41 次采样，耗时包含跨 `js-string` 桥接的完整 JSON 与 GeoJSON 序列化）：

| 测试场景 | 中位数（Median） | P95 | 输出与包含校验 | 覆盖倍率 |
| :--- | :---: | :---: | :--- | :---: |
| `inspect_point`（谷歌总部 L15 + 全邻域） | `0.026 ms` | `0.029 ms` | `token=808fba024`（`F4` / `L15`） | n/a |
| `S2Cap` 北京 80 km（`max_cells=16`） | `0.156 ms` | `0.298 ms` | `13 单元` / `verified=true` | `1.68×` |
| `S2Cap` 谷歌总部 10 km（`max_cells=16`） | `0.187 ms` | `0.385 ms` | `16 单元` / `verified=true` | `1.61×` |
| `S2LatLngRect` 斐济 `±180°`（`max_cells=16`） | `0.175 ms` | `0.328 ms` | `16 单元` / `verified=true` | `1.39×` |
| `S2Cap` 北极点 1350 km（`max_cells=24`） | `0.231 ms` | `0.502 ms` | `21 单元` / `verified=true` | `1.47×` |
| 大圆航线 北京至旧金山（`240 km` 走廊） | `0.291 ms` | `0.554 ms` | `24 单元` / `verified=true` | `2.14×` |
| `S2Polygon` 带孔海湾多边形（`max_cells=24`） | `0.698 ms` | `0.899 ms` | `18 单元` / `verified=true` | `1.73×` |

所有场景中位耗时均在 `0.70 ms` 以内，远低于 60 Hz 单帧 `16.7 ms` 渲染预算。

---

## 快速上手

### MoonBit 库调用示例

```moonbit
///|
test "readme quickstart" {
  // 1. 将经纬度编码为 64 位希尔伯特 S2CellId 并查询邻域
  let googleplex = @moons2.S2LatLng::from_degrees(37.4220, -122.0841)
  let cell_l15 = @moons2.S2CellId::from_lat_lng(googleplex).parent(15)
  assert_eq(cell_l15.to_token(), "808fba024")
  assert_eq(cell_l15.all_neighbors(15).length(), 8)

  // 2. 覆盖跨越国际日期变更线的斐济矩形（东经 176.2° 至 西经 177.8°）
  let fiji = @moons2.S2LatLngRect::from_degrees(-20.5, 176.2, -15.2, -177.8)
  let coverer = match
    @moons2.S2RegionCoverer::new(
      @moons2.CovererOptions::default(min_level=4, max_level=12, max_cells=16),
    ) {
    Ok(c) => c
    Err(_) => @moons2.S2RegionCoverer::default()
  }
  let covered_ids = coverer.cover_rect(fiji)
  let union = @moons2.S2CellUnion::from_ids(covered_ids)
  assert_true(union.contains_point(fiji.center().to_point()))
  assert_true(@moons2.cells_to_geojson(covered_ids).contains("FeatureCollection"))
}
```

### 编译、测试与启动 3D 地球仪工作台

```bash
# 全目标零警告类型与格式检查
moon check --deny-warn --target all
moon fmt --check

# 在 WASM-GC / JS / WASM / Native 全目标运行完整测试套件
moon test --target wasm-gc --release
moon test --target js --release
moon test --target wasm --release
moon test --target native --release

# 运行 CLI 演示
moon run cmd/main --target wasm-gc

# 构建 web/engine/moons2.wasm 与 web/engine/moons2.js 并启动本地观测台
./scripts/build-web.sh        # Windows 请运行: .\scripts\build-web.ps1
node scripts/serve-web.mjs    # 浏览器打开 http://127.0.0.1:4174/

# 运行 WASM-GC 基准测试与浏览器端到端冒烟测试
node scripts/bench.mjs
node scripts/smoke-studio.mjs
```

---

## 致谢与开源协议

MoonS2 是完全原创、纯 MoonBit 净室实现的球面几何库，算法规范与立方体希尔伯特空间索引设计致敬 **Google S2 Geometry**（`https://github.com/google/s2geometry`，Apache License 2.0）。本项目未复制或通过 FFI 封装任何上游 C++ / Go / Java / Rust 代码。

本项目基于 **Apache License 2.0** 开源，详见 [LICENSE](./LICENSE)。
