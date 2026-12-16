# MoonS2 (`hollynoob114/moons2`)

<p>
  <a href="./README.md">English</a> | <strong>简体中文</strong>
</p>

**纯 MoonBit 净室实现的 Google S2 核心球面几何引擎 — 64 位 `S²` 希尔伯特单元索引、三阶段二进分数 + 简单性模拟（SoS）球面谓词、优先队列 `S2RegionCoverer`、RFC 7946 GeoJSON 读写，以及 269.9 KiB WebAssembly GC 实时 3D 地球仪工作台。**

![MoonS2 3D 球面几何观测台 — 青蓝图主题（北京至旧金山跨太平洋大圆航线 S2 覆盖）](./docs/studio-zh.png)

---

## 为什么构建 MoonS2？

平面地图投影往往会在南北极点或 `±180°` 反子午线接缝处产生面积、角度或边界连续性畸变。Google S2 将单位球面 `S²` 投影至正立方体六个面，并用一条统一的 64 位希尔伯特空间填充曲线对全球任意尺度单元进行分层索引。

**MoonS2** 以 **零第三方外部依赖**（仅使用标准库 `moonbitlang/core`）在 **MoonBit 1.0** 中净室实现了这一核心球面几何栈，在 `wasm-gc`、`js`、`wasm` 与 `native` 全目标下零警告通过编译与测试：

1. **64 位希尔伯特 `S2CellId`（`UInt64`）**：3 位立方体面号（`0..5`）+ 至多 60 位希尔伯特位置码（`L0..L30`，叶单元精度可达亚平方厘米级）+ 哨兵最低有效位 `1`；内置 4 位查表、规范十六进制 Token 编解码（`to_token` / 严格校验 `from_token`）、防溢出环形步进（`advance_wrap`），以及跨面邻域查询（`edge_neighbors`、`vertex_neighbors` 与去重排序的同层级 `all_neighbors`：0 级立方体面各有 4 个同级邻面，1..30 级位于立方体 8 个顶角处的单元精确返回 7 个不重复同级邻域，其余位置返回 8 个）。
2. **二次立方体投影与单元度量**：实现二次投影 `st_to_uv`（`s ≥ 0.5` 时为 `(1/3)·(4s² - 1)`，`s < 0.5` 时为 `(1/3)·(1 - 4(1 - s)²)`）与逆投影 `uv_to_st`、六面右手正交标架、精确/近似/平均面积与边长层级度量，以及免三角函数的平方弦角运算 `S1ChordAngle`。
3. **三阶段精确球面谓词**：快速浮点初筛（`3.6548 · DBL_EPSILON`）→ 精确任意精度二进分数 `BigInt` 3×3 行列式 → 13 项确定性 **Simulation of Simplicity (SoS)** 打破平局；完整提供 `robust_cross_prod`、`crossing_sign`、`get_intersection` 及 L'Huilier + Girard 混合球面三角形面积计算。
4. **跨反子午线与极点安全的球面区域（`S2Region`）**：
   - `S2Cap`：以中心点与平方欧氏弦长 `r²` 参数化的球面圆冠（`r² = 2` 表示半球），支持 `r² ≥ 2` 超半球大冠的对跖补集包含判定
   - `S2LatLngRect`：原生支持跨越 `±180°` 反子午线的反向经度区间（`S1Interval` 上 `lo > hi`），并采用极区无相消的面积与质心公式
   - `S2Loop` 与 `S2Polygon`：严格校验构造，拒绝重复顶点、对跖边、共享/反向边与自相交环；基于 `S2Point::origin()` 奇偶性支持极区多边形与多层外壳/内孔/岛屿嵌套
   - `S2CellUnion`：规范化 `normalize`（排序、剔除被包含子孙单元，并递归将共享同一父节点的 4 个不同同级子单元合并为父单元），支持并/交/差集合运算及带预算的 `denormalize_checked`
5. **最优优先 `S2RegionCoverer` 与 RFC 7946 GeoJSON**：优先队列球面覆盖器支持 `min_level`、`max_level`、`level_mod`、`max_cells`、`get_covering_checked`、`get_interior_covering_checked`、`get_fast_covering` 与大圆航线走廊覆盖 `cover_polyline`（遵循 `min_level` 优先与显式资源预算），并提供跨 `±180°` 切分与极区闭合的 RFC 7946 GeoJSON 读写及单次往返 JSON API（`api_inspect_point`、`api_cover_query`，返回严格的外部/内部校验结论），并新增批量 `S2ShapeIndex` 查询 API（包含点、相交多边形、最近边）。
6. **Cartographic Observatory 3D 地球仪工作台（`web/`）**：完全离线、零外部 CDN 的高 DPI 3D 正射地球仪与跨 `±180°` 无撕裂 2D 等距圆柱地图，由 `web/engine/moons2.wasm`（`WASM-GC`，降级时诚实标识为 `MoonBit JS`）实时驱动；支持 **观测夜 / 青蓝图 / 羊皮卷** 三套制图主题、6 大 S2 场景预设、按无符号 S2 编码顺序连接覆盖单元中心（连续区间实线、跨间隙虚线）、全部 12 条立方体六面边界、64 位 `S2CellId` 二进制位检视器、一键 `中文 / EN` 切换与经过校验的 RFC 7946 GeoJSON 导出。

---

## 核心架构

| 文件 / 包 | 职责 | 核心算法与数学保证 |
| :--- | :--- | :--- |
| `types.mbt` | 公共类型契约与 `S2Region` trait | `S1Angle`、`S1ChordAngle`、`R1Interval`、`S1Interval`、`S2Point`、`S2LatLng`、`S2CellId`、`S2Cell`、`S2Cap`、`S2LatLngRect`、`S2Loop`、`S2Polygon`、`S2CellUnion`、`CovererOptions`、`S2Error` |
| `s1.mbt` | 1D 角度与圆周区间 | 免三角函数 `S1ChordAngle`，精确跨 `±180°` 的 `S1Interval`（全圆 `[-π, +π]`、空集 `[+π, -π]`） |
| `s2_point.mbt`, `s2_latlng.mbt` | 单位球面点与经纬度 | 次正规/溢出安全 `normalize`、浮点 Haversine 球面距离公式 `get_distance`、IEEE `[-π, +π]` 规范化 |
| `s2_proj.mbt` | 二次立方体球面投影 | `st_to_uv` / `uv_to_st`、六面标架（`face_uv_to_xyz`、`get_u_norm`、`get_v_norm`）、二次投影层级度量 |
| `s2_cell_id.mbt`, `s2_cell.mbt` | 64 位希尔伯特索引与单元几何 | 4 位查表、严格 `from_token`、去重同级 `all_neighbors`、面标架精确距离 |
| `s2_predicates.mbt` | 精确球面几何谓词 | 三阶段初筛 → 二进 `BigInt` 3×3 行列式 → 13 项 SoS、`robust_cross_prod`、L'Huilier + Girard 面积 |
| `s2_cap.mbt`, `s2_rect.mbt` | 球冠与跨反子午线矩形 | `r² ≥ 2` 对跖校验、稳定球面矩形面积 `Δλ · abs(sin φ₂ - sin φ₁)`（`Δλ` 为弧度经度跨度） |
| `s2_loop.mbt`, `s2_polygon.mbt` | 球面环与带孔多边形 | `S2Point::origin()` 极点安全奇偶判定、带误差边距的 UV 单元判定、外壳/内孔/岛屿嵌套森林 |
| `s2_cell_union.mbt`, `s2_coverer.mbt` | 单元并集与优先队列覆盖器 | 4 子节点父合并、最优优先 S2 堆调度、带预算的外部/内部/航线走廊覆盖 |
| `s2_geojson.mbt`, `s2_api.mbt` | RFC 7946 GeoJSON 与工作台 API | 跨接缝与极区 GeoJSON 读写、严格校验 `api_inspect_point`、`api_cover_query`、批量 `api_shape_query` |
| `s2_shape_index.mbt` | 批量空间索引与查询 | 稳定形状 ID，支持点、折线、多边形、包含、相交和最近边查询 |
| `bridge/` | 跨语言导出库（`wasm-gc` / `js`） | 基于 `use-js-builtin-string` 的 `#export_name` 导出，经脚本暂存与 ABI 校验输出至 `web/engine/moons2.{wasm,js}`（`269.9 KiB` WASM） |
| `cmd/main/` | 可运行 CLI 演示程序 | 演示 Token 编解码往返校验、顶角 7 邻域断言、斐济 `±180°` 覆盖、北京球冠覆盖与 GeoJSON 预览 |
| `web/` | **MoonS2 3D 球面几何观测台** | 离线 3D/2D 画布、三套制图主题、64 位位检视器、一键 `中文 / EN` 切换、已校验 GeoJSON 导出 |

---

## WASM-GC 实测性能

在 **Node v24.19.0 / AMD Ryzen 9 7940H** 与 **MoonBit `1.0.0-rc1+3c0520448`** 上通过 `node scripts/bench.mjs` 实测 `web/engine/moons2.wasm`（**269.9 KiB** / 276,423 字节，`sha256:f05cc7342e4ae55c`，经 30 次全局 V8 JIT 预热 + 12 次单用例预热 + 41 次采样，且在计时外逐条校验全部 41 次返回的合法性与确定性）。耗时统计跨 `js-string` 桥接的完整 WASM-GC 计算与 JSON/GeoJSON 序列化（不含浏览器 JS 解析与 Canvas 渲染）：

| 测试场景 | 中位数（Median） | P95 | 最大值（Max） | 输出与校验结论 | 覆盖倍率 |
| :--- | :---: | :---: | :---: | :--- | :---: |
| `inspect_point`（谷歌总部 L15 + 全邻域） | `0.010 ms` | `0.020 ms` | `0.206 ms` | `token=808fba024`（`F4` / `L15`） | n/a |
| `S2Cap` 北京 80 km（`max_cells=16`） | `0.268 ms` | `0.466 ms` | `0.551 ms` | `13 单元` / `sound_exterior=true` | `1.68×` |
| `S2Cap` 谷歌总部 10 km（`max_cells=16`） | `0.278 ms` | `0.465 ms` | `0.541 ms` | `16 单元` / `sound_exterior=true` | `1.61×` |
| `S2LatLngRect` 斐济 `±180°`（`max_cells=16`） | `0.199 ms` | `0.414 ms` | `0.469 ms` | `16 单元` / `sound_exterior=true` | `1.39×` |
| `S2Cap` 北极点 1350 km（`max_cells=24`） | `0.617 ms` | `0.953 ms` | `1.446 ms` | `21 单元` / `sound_exterior=true` | `1.47×` |
| 大圆航线 北京至旧金山（`240 km` 距航线半宽，`max_cells=24`） | `0.574 ms` | `0.953 ms` | `1.306 ms` | `24 单元` / `sound_exterior=true` | `2.14×` |
| `S2Polygon` 带孔海湾多边形（`max_cells=24`） | `0.377 ms` | `0.681 ms` | `0.770 ms` | `18 单元` / `sound_exterior=true` | `1.73×` |
| `S2Cap` 零半径点球冠（可空覆盖倍率验证） | `0.053 ms` | `0.066 ms` | `0.303 ms` | `4 单元` / `sound_exterior=true` | n/a |

上述 8 项桥接实测中位数位于 `0.010 ms` 至 `0.617 ms`（P95 位于 `0.020 ms` 至 `0.953 ms`）。

---

## 快速上手

### MoonBit 库调用示例

在您的 `moon.pkg` 中引入 `"hollynoob114/moons2"`（如需解析 GeoJSON 可同时引入 `"moonbitlang/core/json"`）：

```moonbit
///|
test "readme quickstart" {
  // 1. 将经纬度编码为 64 位希尔伯特 S2CellId、验证 Token 往返解码并检查邻域拓扑
  let googleplex = @moons2.S2LatLng::from_degrees(37.4220, -122.0841)
  let cell_l15 = @moons2.S2CellId::from_lat_lng(googleplex).parent(15)
  let token = cell_l15.to_token()
  assert_eq(token, "808fba024")
  assert_eq(@moons2.S2CellId::from_token(token), Ok(cell_l15))
  assert_eq(cell_l15.all_neighbors(15).length(), 8)
  let corner_l10 = @moons2.S2CellId::from_face_ij(0, 0, 0).parent(10)
  assert_eq(corner_l10.all_neighbors(10).length(), 7)

  // 2. 覆盖跨越 ±180° 反子午线的斐济矩形（东经 176.2° 至 西经 177.8°）并解析校验 GeoJSON
  let fiji = @moons2.S2LatLngRect::from_degrees(-20.5, 176.2, -15.2, -177.8)
  let coverer = match
    @moons2.S2RegionCoverer::new(
      @moons2.CovererOptions::default(min_level=4, max_level=12, max_cells=16),
    ) {
    Ok(c) => c
    Err(_) => abort("invalid coverer options")
  }
  let covered_ids = coverer.cover_rect(fiji)
  let union = @moons2.S2CellUnion::from_ids(covered_ids)
  assert_true(
    union.contains_point(@moons2.S2LatLng::from_degrees(-18.0, 178.0).to_point()),
  )
  assert_true(
    union.contains_point(
      @moons2.S2LatLng::from_degrees(-18.0, -179.0).to_point(),
    ),
  )
  let parsed = @json.parse(@moons2.cells_to_geojson(covered_ids))
  match parsed {
    Object(map) => {
      assert_eq(map.get("type"), Some(Json::string("FeatureCollection")))
      match map.get("features") {
        Some(Array(features)) => assert_eq(features.length(), covered_ids.length())
        _ => abort("GeoJSON missing features array")
      }
    }
    _ => abort("GeoJSON root must be an object")
  }
}
```

### 批量空间查询

MoonBit 可用 `S2ShapeIndex::from_shapes` 建一次索引供多次查询复用。JSON 接口 `api_shape_query`（网页导出名 `shape_query`）每次请求建一次索引，接收 `shapes` 和 `queries` 两个数组。形状 ID 按输入顺序从 0 开始。坐标用度数，按 `[经度, 纬度]` 排列，多边形的环须在末尾重复起点。

- `contains_point` 只查当前位置及其祖先单元的直接覆盖记录。默认 `semi_open` 将相邻多边形的共边分配给一侧。`open` 排除多边形边界。`closed` 包含多边形边界、点形状和折线顶点。折线两顶点之间的点不计入。MoonBit 查询向量有非有限分量或长度不为 1 时，返回空列表。
- `intersects_polygon` 还会查每个查询单元的后代，再精确判断孔洞和岛屿。完全落在孔内、仅共顶点或仅共边的两个多边形都不算相交。
- `closest_edge` 从可能距离最小的非空单元开始查，找到 `max_results` 条边后，随结果更新缩小搜索范围。距离相同时依次按形状 ID、边 ID 排序。折线按测地线段覆盖，相邻顶点不能互为对跖点。

单次 JSON 请求最多含 256 个形状和 256 条查询，两个数组合计最多 8,192 个坐标、8,000 条边。输入坐标计入闭环重复点，多边形细分成球面边后也受总量限制。每条折线最多 4,096 个坐标。超限返回 `ResourceLimit`。

在六个预设中任选一个，点击**运行索引演示**。十字落在两个多边形内，虚线区域与全部四个形状相交。高亮折线是最近边，面板显示距离（公里）。再次点击可清除演示图层。

### 编译、测试、基准与启动工作台

```bash
# 1. 全目标零警告类型与格式检查
moon check --deny-warn --target all
moon fmt --check

# 2. 运行全部 65 项测试，含 README.mbt.md 文档示例
# core_test.mbt、regions_test.mbt、coverer_wbtest.mbt、s2_shape_index_test.mbt、
# s2_shape_api_test.mbt、shape_pruning_wbtest.mbt、shape_intersection_test.mbt、shape_budget_test.mbt
moon test --target wasm-gc --release
moon test --target js --release
moon test --target wasm --release
moon test --target native --release

# 3. 运行 CLI 演示
moon run cmd/main --target wasm-gc

# 4. 构建并自动校验 web/engine/moons2.wasm 与 web/engine/moons2.js
sh scripts/build-web.sh        # Windows 请运行: .\scripts\build-web.ps1

# 5. 运行 WASM-GC 基准测试（独立运行）
node scripts/bench.mjs

# 6. 运行自托管浏览器端到端冒烟测试（脚本自动启停临时本地服务）
npm install --no-save playwright@1.65.2
npx --no-install playwright install chromium
# Playwright 自带的 Chromium 启动失败时，脚本依次尝试 CHROME_PATH、本机 Chrome 或 Edge。
node scripts/smoke-studio.mjs

# 7. 在前台启动交互式观测台（随后浏览器打开 http://127.0.0.1:4174/）
node scripts/serve-web.mjs
```

---

## 致谢与开源协议

MoonS2 的 `.mbt` 源码为原创、纯 MoonBit 净室实现，算法规范与立方体希尔伯特空间索引设计致敬 **Google S2 Geometry**（`https://github.com/google/s2geometry`，Apache License 2.0）；MoonS2 自身源码未复制或通过 FFI 封装任何上游 C++ / Go / Java / Rust 代码。

随仓库分发的预编译网页引擎产物（`web/engine/moons2.js` 与 `web/engine/moons2.wasm`）由 MoonBit 工具链编译生成，静态包含 `moonbitlang/core`（Apache License 2.0）标准库与运行时组件，其中包括源自 Go 的数值解析（`internal/strconv`）与大整数（`bigint`）组件（BSD-3-Clause），以及源自 fdlibm、V8、musl、FreeBSD msun 与 Ryū 的上游组件。完整的上游版权声明、许可条件与免责声明已随附于 [NOTICE](./NOTICE)、[web/engine/THIRD_PARTY_LICENSES.txt](./web/engine/THIRD_PARTY_LICENSES.txt) 及 `web/engine/moons2.js` 文件头部。

本项目基于 **Apache License 2.0** 开源，详见 [LICENSE](./LICENSE) 与 [NOTICE](./NOTICE)。
