# MoonS2

[English](./README.md) · **简体中文** · [快速上手](#快速上手) · [海岸线实测](#震中与海岸线) · [本地复验](#本地复验) · [Mooncakes](https://mooncakes.io/docs/Hollynoob114/moons2) · [更新记录](CHANGELOG.md)

**MoonS2 是用纯 MoonBit 编写的球面几何与空间索引库。** 它实现了 Google S2 的一部分功能，可裁剪跨日界线航线、计算带孔区域交集，也可在 [4,994 条海岸线段上查找距震中最近的一段](#震中与海岸线)。

## 核心能力与验证

- **四端构建**无需第三方依赖。在 `moonc 1.0.0-rc3` 下，WASM-GC、JS、WASM、Native 各通过 [140/140 项测试](https://github.com/Hollynoob114/moons2/actions/workflows/ci.yml)。
- **四端 Cell ID 一致**。用 [736 组面界与相邻浮点输入](scripts/differential/README.md#what-a-row-means)逐项核对 L30 编码，每组只接受一个结果。另有 2,662 组 `s2sphere` 对照和 2,232 组立方体顶角整数网格检查。
- **精确方向谓词**分三步求值。浮点初筛 → 二进有理数的 `BigInt` 精确 3×3 行列式 → 13 项符号扰动（SoS）。
- **球面折线** [`S2Polyline`](#球面折线) 支持测距、投影和裁剪。对照 [Google S2 Java 2.0.0 的 128 条折线](scripts/differential/README.md#spherical-polylines)，另在 JS 和 WASM-GC 上各做 3,000 次固定种子的反转校验。
- **带孔多边形求交** [`S2Polygon::intersection`](#球面多边形交集) 对照 [177 组 Google S2 Java 用例](scripts/differential/README.md#polygon-intersection)，最大面积绝对误差约为 `1.11e-15 sr`，[第 19 例以 75 位精度独立复算](scripts/differential/README.md#case-19-area-discrepancy)。
- **最近边搜索**采用自适应 3D BVH，可[回放真实遍历事件](#查看最近边搜索过程)。[1,507 个震中](#震中与海岸线)逐项通过 Java 穷举核验。[2026-12-17 归档](docs/M2.5.md)共 357 行基准，11,424 个结果逐项对照独立参考实现，最大角距误差约为 `8.47e-16 rad`。

**WASM-GC 交互演示** · [五个页面均可离线运行](#本地复验) · [概览](https://hollynoob114.github.io/moons2/home.html?lang=zh) · [几何实验室](https://hollynoob114.github.io/moons2/geometry-lab.html?lang=zh&tool=intersection) · [索引实验室](https://hollynoob114.github.io/moons2/index-lab.html?lang=zh&scene=bvh) · [工作台](https://hollynoob114.github.io/moons2/?lang=zh) · [性能基准](https://hollynoob114.github.io/moons2/benchmarks.html?lang=zh)

![几何实验室实机对照，左为跨日界线观测带，中为孔内探针，右为沿 ±180° 切开的两片 GeoJSON](./docs/geometry-lab-zh.png)

[试算 ±180° 带孔观测带](https://hollynoob114.github.io/moons2/geometry-lab.html?lang=zh&tool=intersection)。上图并排展示了同一算例在三种视图下的实机截图。交集占观测带的 **67.48%**（`0.029409 sr`），红色探针落在 180° 经线上的孔内。导出 GeoJSON 时，这个连通区域沿日界线切成两片。

## 快速上手

### 安装与运行

在现有 MoonBit 项目根目录中安装。模块名区分大小写，发布账号为 `Hollynoob114`。

```sh
moon add Hollynoob114/moons2@0.1.3
```

也可以从源码运行示例。本仓库使用 MoonBit `1.0.0-rc3+59b6157b9` 验证。

```sh
git clone https://github.com/Hollynoob114/moons2.git
cd moons2
moon run cmd/main --target wasm-gc
moon run examples/route --target wasm-gc
moon run examples/intersection --target wasm-gc
```

### 震中与海岸线

2024 年的 5 级及以上地震中，有多少震中距地图上的海岸线不超过 50 公里？在这份 USGS 快照中，答案是 **1,507 个中的 324 个**。MoonS2 搜索 Natural Earth 1∶110,000,000简化海岸线上的 4,994 条大圆弧，距离以这份世界地图的线条为准。

```sh
moon run scripts/coast --target wasm-gc --release
moon run scripts/coast --target wasm-gc --release -- --point 37.4933 137.2491
```

第一条记录 `us6000m0xj` 距第 67 号海岸线的第 27 号线段 **46.56 公里**。可把两个数字换成自己的纬度、经度，单位为度。仓库已带齐离线运行所需的数据。

四端各检查了 **20,307 / 7,525,958** 个点边组合。Google S2 Java 穷举同一批几何数据，1,507 次查询的线段编号都在可接受答案中，包括 890 次并列。最大角距绝对误差为 `2.55e-16 rad`。[数据来源、独立答案与验证命令](scripts/coast/README.md)

| Native 发布构建，Ryzen 9 7940H | 建索引中位数 | 预热后单次查询 | 50 公里范围候选总数 |
| --- | ---: | ---: | ---: |
| MoonS2 默认 L12，每条线预算 32 个单元 | 6.30 ms | 5.08 µs | 711 |
| MoonS2 L12，每条线预算 8 个单元（`--compact`） | 2.99 ms | 5.60 µs | 1,169 |
| MoonS2 L0（`--faces`） | 0.87 ms | 5.70 µs | 39,167 |
| Go S2 | 3.14 ms | 7.74 µs | — |

同一台机器上，默认建索引耗时从 0.1.2 的 261.62 ms 降到 0.1.3 的 6.30 ms。L12 设 `max_cells_per_shape=8` 时，24 轮里有 17 轮建索引快于 Go S2，两者的耗时区间有重叠。[Windows x64、rc3 和 Go 1.27.5 的测试方法与原始记录](scripts/coast/README.md#native-timings)

只查最近边时可用 `cell_level=0`。三档配置在每一端的最近边结果逐行相同。表格最后一列统计 1,507 次球冠范围查询返回的候选海岸线总数。三档都保留了 Java 穷举得到的全部 332 组 50 公里内的震中与海岸线配对，默认配置需要进一步复核的候选最少。

### MoonBit 库调用示例

在调用包的 `moon.pkg` 中加入以下测试依赖，把下方任意一段或两段测试保存为 `quickstart_test.mbt`，在同一目录执行 `moon test quickstart_test.mbt --target wasm-gc`。

```text
import {
  "Hollynoob114/moons2",
  "moonbitlang/core/json",
} for "test"
```

取上面第 67 号海岸线的第 26 至 28 号线段。第 27 号线段在这个三段样本中的编号为 1。坐标顺序为 `(纬度, 经度)`，单位为度。

```moonbit
///|
test "nearest coastline to USGS event us6000m0xj" {
  let vertices = [
    (35.527134, 135.677538),
    (37.304984, 136.723831),
    (36.827391, 137.390612),
    (37.827485, 138.857602),
  ].map(p => @moons2.S2LatLng::from_degrees(p.0, p.1).to_point())
  let coast = @moons2.S2Shape::polyline(vertices).unwrap()
  let index = @moons2.S2ShapeIndex::from_shapes([coast], cell_level=0).unwrap()
  let query = @moons2.S2ClosestEdgeQuery::new(index)
  let p = @moons2.S2LatLng::from_degrees(37.4933, 137.2491).to_point()
  let hit = query.find_closest(p, max_results=1).unwrap()[0]
  let km = hit.distance_radians() * @moons2.EARTH_RADIUS_METERS / 1000.0
  assert_eq(hit.edge_id(), 1)
  assert_true((km - 46.56).abs() < 0.005)
}
```

### 单元编码与跨日界线覆盖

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

在[工作台](https://hollynoob114.github.io/moons2/?lang=zh)查看单元的 Hilbert 编码和邻居，或将覆盖结果导出为 GeoJSON。切换到斐济预设，可以观察覆盖单元如何跨过 ±180° 经线。

![工作台展示北京至旧金山跨太平洋大圆航线的 S2 覆盖](./docs/studio-zh.png)

### 球面折线

`S2Polyline` 支持测量航线、按累计弧长插值、查询最近投影和按带孔多边形裁剪。运行 `moon run examples/route --target wasm-gc`，可复现从东经 174° 到西经 174° 的赤道航线。全程 1,334.34 公里，扣除围栏外和孔内部分，剩下的两段合计 667.17 公里。

`S2Polyline::from_lat_lng_degrees` 使用度制的 `(纬度, 经度)`，[`polyline_query` 接口](docs/M3_API_DRAFT.md#polyline_query)使用 `[经度, 纬度]`。航段和围栏边都沿球面短大圆弧。要排除沿边行走的片段，在 MoonBit 里传 `closed=false`，在 JSON 里传 `"boundary":"open"`。

### 球面多边形交集

MoonBit 使用 `a.intersection(b)`。JS 和 WASM-GC 的 [`polygon_boolean`](docs/M3_API_DRAFT.md#polygon_boolean) 支持 `"operation":"intersection"`。交集可包含多个独立区域和孔。只共边或只在顶点接触时返回空集。JSON 响应包括球面环、以球面度为单位的面积和用于绘图的 GeoJSON。并集、差集和对称差仍待实现。

运行 `moon run examples/intersection --target wasm-gc`，可复现模拟卫星观测带与带孔统计区求交。在[几何实验室](https://hollynoob114.github.io/moons2/geometry-lab.html?lang=zh&tool=intersection)保留默认交集，依次点击赤道上的三个探针。东经 178° 和西经 178° 均命中交集，180° 则落在孔内。

运行 `node scripts/check-intersection-bridge.mjs` 可逐点核对 204 个有向环的 1,239 个顶点，其中 36 个环是孔。脚本还会交换两个输入的次序、反转输入环的绕向，再核对结果。

### 批量空间查询

MoonBit 可用 `S2ShapeIndex::from_shapes` 建一次索引供多次查询复用。JSON 接口 `api_shape_query`（网页导出名 `shape_query`）每次请求建一次索引，接收 `shapes` 和 `queries` 两个数组。形状 ID 按输入顺序从 0 开始。坐标用度数，按 `[经度, 纬度]` 排列，多边形的环须在末尾重复起点。

- `contains_point` 只查当前位置及其祖先单元的直接覆盖记录。默认 `semi_open` 将相邻多边形的共边分配给一侧。`open` 排除多边形边界。`closed` 包含多边形边界、点形状和折线顶点。折线两顶点之间的点不计入。MoonBit 查询向量有非有限分量或长度不为 1 时，返回空列表。
- `intersects_polygon` 还会查每个查询单元的后代，再精确判断孔洞和岛屿。完全落在孔内、仅共顶点或仅共边的两个多边形都不算相交。
- `closest_edge` 优先遍历距离下界较小的子树，找到 `max_results` 条边后，随结果更新缩小搜索范围。距离相同时依次按形状 ID、边 ID 排序。折线按测地线段覆盖，相邻顶点不能互为对跖点。

单次 JSON 请求最多含 256 个形状和 256 条查询，两个数组合计最多 8,192 个坐标、8,000 条边。输入坐标计入闭环重复点，多边形细分成球面边后也受总量限制。每条折线最多 4,096 个坐标。超限返回 `ResourceLimit`。

在六个预设中任选一个，点击**运行索引演示**。十字落在两个多边形内，虚线区域与全部四个形状相交。高亮折线是最近边，面板显示距离（公里）。再次点击可清除演示图层。

### 查看最近边搜索过程

[打开索引实验室，先选择「全球分散」](https://hollynoob114.github.io/moons2/index-lab.html?lang=zh&scene=bvh)。确认点数为 **256**、模式为**自适应**、视图为**全球球面**，点击时间轴第 22 步。节点 N1 的弦长平方下界（`0.5751`）大于当前最优值（`0.0941`），搜索因此跳过整棵子树。

![索引实验室显示三维包围盒、最近点与最后一次剪枝事件](./docs/index-lab-zh.png)

这次查询访问了 **4 个节点**，检查了 **11 条边**，剪去了 **3 棵子树**。自适应和固定 L12 两种搜索都返回 `#55` 号点。[事件记录](docs/M4B_TRACE.md)来自本次查询，归档耗时卡片则取自另一组 5,000 点基准。

设置 `include_stats: true` 获取建树和搜索计数。请求中只有一条 `closest_edge` 查询时，可设置 `include_trace: true` 记录遍历事件。两个开关默认关闭。事件上限默认 512，可通过 `max_trace_events` 指定 1 至 2,048。用 `trace.truncated` 判断事件是否截断，用 `trace.nodes_complete` 判断节点表是否完整。最终命中请读 `results`。

[三组回放样例](docs/m4b-trace.json)分别使用包围盒树、固定单元和顺序扫描。第一组有 28 条边，引擎实际检查 4 条，剪去 1 棵子树。运行 `node scripts/check-adaptive-bridge.mjs` 即可在两种浏览器引擎上复核。

## 自适应最近边

`S2ShapeIndex::new` 和 `from_shapes` 默认启用自适应最近边。包含、相交和候选集
继续使用 S2 覆盖，层级默认 12，每个形状的单元预算默认 32。最近边另建三维包围盒树，
每个点或连续短边块仅存一份。纯点不超过 32 个或混合数据不超过 16 条边时直接扫描。
显式层级仍约束 S2 覆盖。设置 `adaptive=false`（JSON 用 `"adaptive": false`）
即可恢复 M2 的固定单元遍历。

```moonbit
///|
test "reuse an adaptive index" {
  let p = @moons2.S2LatLng::from_degrees(23.123, 113.321).to_point()
  let shapes = Array::makei(256, i => {
    let lng = 113.321 + i.to_double() * 0.000001
    @moons2.S2Shape::point(
      @moons2.S2LatLng::from_degrees(23.123, lng).to_point(),
    )
  })
  let index = @moons2.S2ShapeIndex::from_shapes(shapes).unwrap()
  let query = @moons2.S2ClosestEdgeQuery::new(index)
  let (hits, stats) = query.find_closest_with_stats(p).unwrap()
  assert_eq(hits[0].shape_id(), 0)
  assert_true(stats.splits > 0)
  index.add(@moons2.S2Shape::point(p)).unwrap()
  let pair = query.find_closest(p, max_results=2).unwrap()
  assert_eq(pair.map(h => h.shape_id()), [0, 256])
}
```

[可复跑的基准](docs/M2.5.md)中，5,000 个局部点全在同一个 L12 桶，
自适应查询最近一点平均只检查 30.84 个点。JS 查询耗时 1.221 µs，弦长全扫为
10.977 µs，建库另需 8.917 ms。100 点时 JS 和 WASM-GC 仍是弦长全扫更快。
运行 `node scripts/bench-adaptive.mjs` 可复测，加 `--check-csv` 可核对
[含 Native 的原始记录](docs/m25-index.csv)。

同一批局部点的 JS 第二轮为 0.402 µs，归档保留第一轮。Native 局部点若只复用
1,024 次，含建库每次为 7.824 µs，弦长全扫为 4.348 µs。运行
`node scripts/test-adaptive-archive.mjs` 可检查校验器能否识别损坏的归档记录。

### 数值边界

四端输入 `(0°, 45°)` 都得到 L12 编码 `17fffff`。经度增加到下一个可表示的浮点数 `45.00000000000001°` 时，编码变为 `3d55555`。从 0.1.3 起，投影使用 `moonbitlang/core` 中按 binary64 正确舍入的正弦和余弦。同一 XYZ 向量的分量绝对值恰好相等时，S2 按 `z`、`y`、`x` 的优先级选面，例如 `(1, 1, 0)` 归入 y 面。[边界验证方法](scripts/differential/README.md#what-a-row-means)

读取旧版本已保存的键时，用 `S2CellId::from_token` 解码。用原始经纬度重新计算面界点时，键值可能变化。几何计算时，`S2LatLng::to_point()` 将纬度恰为 ±π/2 的位置转为极轴。

球冠中心方向为 `(6, 3, 0)`、高度为 `0.051316701949486204` 时，球冠触及 `(1, 1, 0)` 方向的接缝。0.1.2 在外覆盖中保留可能接触边或顶点的单元，生成内覆盖时还会检查补集球冠。[回归反例与 7,920 组临界输入](scripts/differential/README.md#cap-contacts)

极小球冠用 `S2Cap::from_center_angle` 构造，以 `get_radius()` 取回角半径。`S2Cap` 的私有字段保留平方下溢前的正半径。包外手写结构体字面量请改用 `S2Cap::from_center_chord_angle(center, radius)`，两个公开字段仍可读。运行 `python -B scripts/audit-adaptive.py` 可检查回归测试是否捕获注入的故障。

## M2 库级审计

[几何审计](docs/M2.md)和[实测数据](docs/m2-index.csv)分别记录建索引与复用查询成本。
运行 `node scripts/bench-index.mjs` 可离线复测 JS 和 WASM-GC 共 72 组配置，
逐查询对照[独立参考计算](scripts/indexbench/reference.mjs)核对形状编号、边编号和角距。
加 `--check-csv` 可复核已保存的结果。立方体顶角、孔洞、外覆盖补集和球冠规范性
的检查方法见[离线对拍说明](scripts/differential/README.md)。

近对跖角距请用 `point_to_edge_distance_radians` 或 `S2ClosestEdgeQuery::find_closest`。
即便弦长平方舍入为 4，两者也能区分角距。JSON 与库查询的上限均在 [0, π] 内，
等于上限时保留结果，等距时依次按形状编号和边编号升序排列。
相邻闭单元都能找到公共边界上的点，点查询仍走唯一归属桶。
极小距离应使用角距接口，平方弦长可能下溢。

## WASM-GC 桥接实测

以下为历史测量数据。在 AMD Ryzen 9 7940H、Node v24.19.0、MoonBit `1.0.0-rc1+3c0520448` 上运行一次 `node scripts/bench.mjs`。当时使用的[引擎](docs/M4B_TRACE.md)大小为 304,171 字节（297.0 KiB，SHA-256 前缀 `f125292e9b406a6f`）。每个场景预热后计时 41 次，包含引擎调用和 JSON 序列化。结果校验、浏览器解析和绘制均不计时。

| 测试场景 | 中位数（Median） | P95 | 最大值（Max） | 输出与校验结论 | 覆盖倍率 |
| :--- | :---: | :---: | :---: | :--- | :---: |
| `inspect_point`（谷歌总部 L15 + 全邻域） | `0.016 ms` | `0.033 ms` | `0.118 ms` | `token=808fba024`（`F4` / `L15`） | n/a |
| `S2Cap` 北京 80 km（`max_cells=16`） | `0.508 ms` | `1.129 ms` | `2.729 ms` | `13 单元` / `sound_exterior=true` | `1.68×` |
| `S2Cap` 谷歌总部 10 km（`max_cells=16`） | `0.571 ms` | `0.912 ms` | `0.985 ms` | `16 单元` / `sound_exterior=true` | `1.61×` |
| `S2LatLngRect` 斐济 `±180°`（`max_cells=16`） | `0.346 ms` | `0.615 ms` | `0.859 ms` | `16 单元` / `sound_exterior=true` | `1.39×` |
| `S2Cap` 北极点 1350 km（`max_cells=24`） | `1.096 ms` | `1.952 ms` | `2.230 ms` | `21 单元` / `sound_exterior=true` | `1.47×` |
| 大圆航线 北京至旧金山（`240 km` 距航线半宽，`max_cells=24`） | `0.905 ms` | `1.692 ms` | `2.095 ms` | `24 单元` / `sound_exterior=true` | `2.14×` |
| `S2Polygon` 带孔海湾多边形（`max_cells=24`） | `0.692 ms` | `1.080 ms` | `1.322 ms` | `18 单元` / `sound_exterior=true` | `1.73×` |
| `S2Cap` 零半径点球冠（可空覆盖倍率验证） | `0.066 ms` | `0.141 ms` | `0.206 ms` | `4 单元` / `sound_exterior=true` | n/a |

## 本地复验

构建与提交说明见[贡献指南](CONTRIBUTING.md)。

使用 MoonBit `1.0.0-rc3+59b6157b9` 和 Node 24.19.0。Native 还需 C 工具链。在仓库根目录运行 `node scripts/serve-web.mjs`，即可在[本地工作台](http://127.0.0.1:4174/)试用仓库自带引擎。Windows 重建时请将下方的 shell 构建命令换成 `.\scripts\build-web.ps1`。

五个页面均可离线运行，无需后端或 CDN。其中四页通过 WASM-GC 或备用 JS 引擎在本地计算。[性能基准](https://hollynoob114.github.io/moons2/benchmarks.html?lang=zh)分别展示建索引和查询的耗时，数据来自 2026-12-17 归档的 357 行主表和 72 行小集合对照。

仓库每个目标运行 140 项测试，含三段 README 示例。Mooncakes 发布包带有 134 项测试，另 6 项差分测试位于仓库的 `scripts/differential/` 目录中。海岸线验证与计时归档检查使用 Python 3.10+ 标准库。浏览器测试自动开关临时服务器。

```sh
moon check --deny-warn --target all
moon fmt --check
moon build --target all --release
moon test --target wasm-gc --release
moon test --target js --release
moon test --target wasm --release
moon test --target native --release
python -B scripts/coast/verify.py --target all
python -B scripts/coast/benchmark.py --check-csv scripts/coast/native-0.1.3.csv
moon run cmd/main --target wasm-gc

sh scripts/build-web.sh
moon run examples/route --target wasm-gc
node scripts/check-adaptive-bridge.mjs
node scripts/check-polyline-bridge.mjs
moon run examples/intersection --target wasm-gc
node scripts/check-intersection-bridge.mjs
node scripts/bench-index.mjs --check-csv
node scripts/bench-adaptive.mjs --check-csv
node scripts/test-adaptive-archive.mjs
node scripts/bench.mjs

npm install --no-save playwright@1.65.2
npx --no-install playwright install chromium
node scripts/smoke-studio.mjs
node scripts/test-web-suite.mjs
```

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
| `s2_intersection.mbt`, `s2_intersection_api.mbt` | 球面多边形交集 | 按交点切分短弧、组装有向边界和输出 `polygon_boolean` 结果 |
| `s2_polyline.mbt`, `s2_polyline_clip.mbt`, `s2_polyline_api.mbt` | 球面折线 | 弧长、插值、投影、围栏裁剪和 `api_polyline_query` |
| `s2_geojson.mbt`, `s2_api.mbt` | RFC 7946 GeoJSON 与工作台 API | 跨接缝与极区 GeoJSON 读写、严格校验 `api_inspect_point`、`api_cover_query`、批量 `api_shape_query` |
| `s2_shape_index.mbt`, `s2_line_cover.mbt`, `s2_edge_tree.mbt`, `s2_edge_search.mbt`, `s2_edge_trace.mbt`, `s2_shape_response.mbt` | 批量空间索引与查询 | 稳定形状 ID，支持点、折线、多边形、包含、相交和最近边查询 |
| `bridge/` | 跨语言导出库（`wasm-gc` / `js`） | 基于 `use-js-builtin-string` 的 `#export_name` 导出，经脚本暂存与 ABI 校验输出至 `web/engine/moons2.{wasm,js}`（`347.7 KiB` WASM） |
| `cmd/main/` | 可运行 CLI 演示程序 | 演示 Token 编解码往返校验、顶角 7 邻域断言、斐济 `±180°` 覆盖、北京球冠覆盖与 GeoJSON 预览 |
| `web/` | **MoonS2 3D 球面几何观测台** | 离线 3D/2D 画布、三套制图主题、64 位位检视器、一键 `中文 / EN` 切换、已校验 GeoJSON 导出 |

## 致谢与开源协议

MoonS2 的 `.mbt` 源码为原创、纯 MoonBit 净室实现，算法规范与立方体希尔伯特空间索引设计致敬 **Google S2 Geometry**（`https://github.com/google/s2geometry`，Apache License 2.0）；MoonS2 自身源码未复制或通过 FFI 封装任何上游 C++ / Go / Java / Rust 代码。

随仓库分发的预编译网页引擎产物（`web/engine/moons2.js` 与 `web/engine/moons2.wasm`）由 MoonBit 工具链编译生成，静态包含 `moonbitlang/core`（Apache License 2.0）标准库与运行时组件，其中包括源自 Go 的数值解析（`internal/strconv`）与大整数（`bigint`）组件（BSD-3-Clause），以及源自 fdlibm、V8、musl、FreeBSD msun 与 Ryū 的上游组件。完整的上游版权声明、许可条件与免责声明已随附于 [NOTICE](./NOTICE)、[web/engine/THIRD_PARTY_LICENSES.txt](./web/engine/THIRD_PARTY_LICENSES.txt) 及 `web/engine/moons2.js` 文件头部。

本项目基于 **Apache License 2.0** 开源，详见 [LICENSE](./LICENSE) 与 [NOTICE](./NOTICE)。
