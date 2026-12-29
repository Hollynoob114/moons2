# M4-B | shape_query 统计与真实遍历回放

`shape_query` 可以返回最近边搜索的工作量和遍历事件。[Index Lab](https://hollynoob114.github.io/moons2/index-lab.html?lang=zh&scene=bvh) 的时间轴按此次查询的 `trace.events` 逐步回放，包围盒来自 `trace.nodes`。另有[三组 API 样例](m4b-trace.json)可在 JS 和 WASM-GC 上复验。

当前引擎的 `version()` 返回 `0.1.4`。客户端接入旧引擎时，应检查响应中是否存在 `stats` 和 `trace`。下表保留 2026-12-17 计时所用的四导出引擎记录，当时尚未加入 [`polyline_query`](M3_API_DRAFT.md#polyline_query) 和 [`polygon_boolean`](M3_API_DRAFT.md#polygon_boolean)。

| 引擎文件 | 字节 | SHA-256 |
| --- | ---: | --- |
| `web/engine/moons2.js` | 1188610 | `859c1c258db533e60116543f24eb9698466ea3af5b34c533f8bc7f896a059b35` |
| `web/engine/moons2.wasm` | 304171 | `f125292e9b406a6fd80dbbcdf926ceeb1d269e714cc1a4149e1e2689f31a5c90` |

## 浏览器接入与回放示例

以下示例使用已加载的 `engine` 和当前场景的 `shapes`。开启轨迹时，每个请求只能包含一条最近边查询。

```js
const request = {
  shapes, cell_level: 12, adaptive: true,
  include_stats: true, include_trace: true, max_trace_events: 512,
  queries: [{type: "closest_edge", coordinates: [113.321, 23.123],
    max_results: 3, max_distance_radians: 0.05}]
}
const response = JSON.parse(engine.shape_query(JSON.stringify(request)))
if (!response.ok) throw new Error(response.error_code ?? response.error)
const {results, stats, trace} = response.queries[0]
const partialTree = trace?.mode === "tree" && trace.nodes_complete === false
const partialEvents = trace?.truncated === true
```

按 `trace.mode` 选画法。`tree` 直接投影 XYZ 盒，通过 `trace.nodes[event.node_id]` 取节点，使用显式父子 ID 连线。`fixed` 显示 S2 单元和计数，`scan` 显示顺扫。单设播放前状态，`seq=0` 已是第一个动作。空 fixed 可无事件。缺少 `trace` 时应提示无法回放。

分别显示两个提示。`partialTree` 时标注「已展示 nodes.length / node_count 个节点」，遇到 `collapsed:true` 只画该真实包围盒，可标注折叠，不补画子树或算作叶。只有 `partialEvents` 为真才提示「事件只展示前缀」。最终命中和工作量读 `results` 与 `stats`。拖动时可只取统计，停下后取轨迹。相同请求只增大预算时可沿用已播放的事件，但需刷新节点表以展开边界。

[可重放样例](m4b-trace.json) 含 `version` 和三组 `cases[].request / response`，由实际 JS 调用写出，WASM-GC 与 JS 均逐对象回放。树例有 28 条边、7 个块、3 个节点，实测 4 条边并剪 1 棵子树。另两例展示 fixed 一次排除两个候选单元和 scan 下 top-2 的变化。

## 输入与兼容性

`api_shape_query` 与 `shape_query` 均接收并返回 JSON 字符串。坐标为 `[经度,纬度]` 度。`closest_edge` 默认 `max_results=1`，范围 1..128，`max_distance_radians` 默认 π，范围 [0,π]，包含等距。按 `(distance_radians, shape_id, edge_id)` 升序。ID 从 0 起，点作一条零长度边，折线按段，多边形按实际建库后的各环连续编号。

| 新顶层字段 | 缺省 | 严格约束 |
| --- | --- | --- |
| `include_stats` | false | JSON 布尔值。成功时给顶层 `index_summary` 和每条最近边查询的 `stats`。允许混合、多条及零条查询，其他查询不加统计 |
| `include_trace` | false | JSON 布尔值。仅允许 `queries` 恰含一个 `closest_edge`，只给该行 `trace` |
| `max_trace_events` | 512 | JSON 数字，数学整数 1..2048。即使不开轨迹也校验。`1.0`、`20e-1` 合法，不能用布尔、字符串、null、小数或越界数，校验原十进制以防舍入过关 |

两开关独立，两者同开才同时返回上述三项。默认及两个开关均为 false 的合法请求沿用原成功和错误字节，关闭时不复制树、不建事件容器。合法选项不改变结果的数值、次序或筛选。没有最近边时 `results:[]`。新增字段不返回 null，可选字段无值即缺省。

- 新字段不合法或轨迹批次不符返回 `{"ok":false,"error":"…","error_code":"InvalidInput"}`。例如 257 条查询带轨迹仍按批次不符处理。未开轨迹则是 `ResourceLimit`。
- 最外层先检查旧请求长度（`String.length() > 2097152`）和嵌套深度 32，再解析 JSON。通过解析后校验新选项，再走旧校验。形状和查询各 ≤256、单折线 ≤4096 个点、坐标 ≤8192、边 ≤8000，含查询坐标、原始重复点和环闭合点的预算检查以及多边形细分后的预算。资源超限沿用 `ResourceLimit`。其他旧错误如坐标越界可只有 `ok:false,error`，整次失败不返回部分结果。仍须检查 `ok`。

## 数据字典与计数

`index_summary = {mode, splits, max_leaf_blocks, node_count, total_edges}` 描述本次批量建库。`total_edges` 按实际形状计，不含查询对象。`splits` 是分裂次数，`max_leaf_blocks` 是最大叶块数，未建树的自适应小集合取全体块数。每个点占一个块，线和环每块 1..4 条相邻弧，长弧单列。`node_count` 只计 BVH，批量构建非空树为 `2*splits+1`。fixed 的以上三个树指标均为 0。

`stats = {mode, splits, max_leaf_blocks, nodes_visited, edges_tested, subtrees_pruned}` 直接来自与 `find_closest_with_stats` 共用的那次搜索。`mode` 是执行路径，分裂及叶大小仍反映建好的结构。计数每条查询从零开始。

| 路径 | 触发条件 | 工作量口径 |
| --- | --- | --- |
| `tree` | 默认 adaptive。纯点 >32 或含弧且边数 >16，并且 k 小于总边数 | 只计真正进入的节点。每个因下界过大而跳过的根或子树计一次，不展开后代。叶内通用块经下界筛除不计子树也不计测边。特化 top-1 点按做弦长比较的点数计，重合点叶可只测最小 ID |
| `scan` | 空库、自适应小集合，或 k ≥ 总边数 | 访问节点及剪枝为零，测试全部边。已有树时摘要仍可能是 tree，查询和轨迹是 scan，轨迹没有树节点 |
| `fixed` | `adaptive:false` | 访问节点为实际出队并进入的有数据 S2 单元，跨单元形状仅第一次测其全部边。剪枝计被下界排除的非空候选单元，含队首超界时一起停查的剩余单元。空单元不计 |

## 回放约定

`trace` 必有 `mode, truncated, nodes, events`。仅 `mode="tree"` 追加 `node_count` 和 `nodes_complete`，单开 trace 也可见。前者是整棵 BVH 的节点数，与 `index_summary.node_count` 一致，后者严格等于 `nodes.length === node_count`。fixed 和 scan 沿用空数组和原字段。

- 全树最多 **511** 个节点时始终按原先序完整输出，包括未访问与被剪枝部分，即使事件预算只有 1。256 点最多有 256 个非空叶、511 个节点。实测 Index Lab 局部 256 点为 21 个节点，前三名为 192、126、115。
- 全树超过 511 个节点时，先列根。按已记录的每个内部节点 `enter_node` 顺序，将实际左右孩子成对追加。事件所指节点、所有祖先和已展开父节点的另一侧孩子都有对应行。压入后恰好截断的孩子仍能定位。数组下标等于 `node_id`，从 0 连续编号，不能由先序推算孩子。编号随查询变化，同一请求改变事件预算时已有编号与事件前缀不变。
- `parent_id, left_id, right_id` 缺失用 −1。`depth` 根为 0，最大 32。`is_leaf` 为真实叶标记，`block_count` 为整个子树的块数。只在折叠的内部节点上加 `collapsed:true`，此时 `is_leaf:false` 且左右均为 −1。真实叶子无折叠标记。仅根就被剪掉的大树可有 `nodes_complete:false`、`truncated:false`、一个节点和一个事件。
- `bbox_xyz` 是搜索直接使用的 `[minX,minY,minZ,maxX,maxY,maxZ]`。点用原单位向量，弧按最大弦长平方的 1/4 加 32ε 外扩，长弧另与保守大圆极值框相交，近对跖按条件放宽。盒可伸出单位球，不截断，不转经纬度重算。

大树的每次非根进入之前都有一个独立的 `queue_child`。记录 E 个事件最多展开 ceil(E/2) 个父节点，因此最多导出 `min(node_count, 1 + 2*ceil(E/2))` 行。默认上限 513 行，2048 事件时最多 2049 行。按父节点已有的分裂数定位源 ID，映射表只随导出部分增长。准备节点和渲染事件的期望时间及辅助空间为 O(E)，另计写出字节。原树仍按完整输入构建，不再为回放遍历或字符串化省略部分。

每个事件都有 `seq, kind, node_id, lower_bound_chord2, best_chord2`。`seq` 从 0 连续递增。树以外 `node_id=-1`，固定路径另带 S2 单元十六进制字符串 `cell_token`。`lower_bound_chord2` 是当前节点或单元的距离下界，scan 用 0。两种 `chord2` 均为无量纲欧氏弦长平方。

- `best_chord2` 是**该时刻用于剪枝的上界**。top-k 未满用查询半径，满后按堆中第 k 项更新，包含数值安全余量。自适应无界初值 5.0，fixed 最多 4.0。不要将 5 或略超 4 的阈值转角度。点特化用原始平方弦加容差。严格下界大于上界才剪，保留距离相同的低 ID。
- `best_shape_id, best_edge_id, best_distance_radians` 三项一同出现，表示已知合法的第一名。距离是弧度，按实测角度保留精度，不能从剪枝阈值反解。尚无合法候选就省略。计数、盒与距离均来自已验证的有限输入及有限运算，不用 NaN、Infinity 或 null 代替哨兵。

| kind | 产生点 |
| --- | --- |
| `queue_child` | BVH 仅在允许下降时发出，紧接实际进入。先搜近侧，另一侧延后重新比较，直接剪掉的兄弟没有入队事件。fixed 为真正压入优先队列，含初始面 |
| `enter_node` | 通过下界检查，计入访问。BVH 根可直接进入，fixed 在弹出后进入 |
| `update_best` | 特化点替换暂存候选，或通用/固定堆接受新成员后立即记录。即使第一名没变也可出现。特化点最终按精确角过滤，超半径的暂存替换只给阈值 |
| `test_leaf` | 本叶或 fixed 的本单元覆盖桶处理结束，`edges_tested` 为本次增量，可为零。fixed 同一单元还可能有后代。可附当前第一名 |
| `prune_node` | 下界严格超界。BVH 一次一棵，fixed 的 `pruned_count` 记录该次一起剔除的单元数，批量停止时仅给队首地址和下界 |
| `fallback_scan` | 开始全扫描，`edges_tested` 是本次将全部比较的边数。空库为 0。没有虚拟叶或入队事件 |

只在出现第 `cap+1` 个真实事件时置 `truncated=true`，保存严格前缀，后续继续搜索和计数。恰好用满预算不算截断。不在搜索后模拟路径。非截断时所有 `enter_node` 数、`test_leaf/fallback_scan` 的测边数之和、`prune_node` 的 `pruned_count ?? 1` 之和分别对应三个查询计数。

实现入口为 `s2_api.mbt`、`s2_shape_index.mbt`、`s2_edge_search.mbt`。`s2_edge_trace.mbt` 保存有界事件，`s2_shape_response.mbt` 负责节点表和事件编号转换。fixed 的队列按 `cell_token` 对齐，同一单元入队、进入、更新、桶结束的下界一致。最小反例见 [fixedLowerRequest](../scripts/trace-cases.mjs)，L0 的 [90,0] 与目标 [0,0] 得到四个 0.585786437626905。剪枝阈值和候选集合的区别可对照 [Google S2 最近边查询实现](https://github.com/google/s2geometry/blob/master/src/s2/s2closest_edge_query_base.h)。这里的 XYZ BVH、包含式半径及事件协议由 MoonS2 定义。

## 实测与预算

2026-12-17，Windows，AMD Ryzen 9 7940H，Node v24.19.0，moonc 1.0.0-rc1+3c0520448，release。每场景 12 轮预热，各阶段各 60 次，单位 ms，按最近秩取分位，P99 在此样本量就是最大值。† 表示确有后续事件。字节为响应 UTF-8 字节。时间是本机观察值，不作为 CI 绝对门槛。

`node scripts/bench-trace.mjs` 在系统临时目录复制必要的 MoonBit 源码并编译独立探针，在 `render_shape_response` 调用处保存一次已完成的查询。准备列含解析、校验、建库、搜索、事件收集及保存结果。序列化列单独重复执行同一渲染函数，包含摘要、命中、节点表选择、编号映射、坐标和事件输出。端到端列直接调用 `web/engine`，从已有请求字符串计至返回并读取字符串中间字符，不含前端 JSON.parse 和绘制。探针和成品在计时外核对完整响应字节。三列独立采样，不能相加或相减推导另一列。

| 引擎 | 场景 | 全树 / 输出 | 事件 | 字节 | 准备 P50 / P95 | 序列化 P50 / P95 / P99 | 端到端 P50 / P95 |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| js | dense | 23 / 23 | 19 | 8374 | 1.0836 / 2.3248 | 0.0482 / 0.1092 / 0.8187 | 1.3214 / 2.1603 |
| js | pole-k128 | 23 / 23 | 250 | 56205 | 1.7374 / 9.9864 | 0.16 / 0.2336 / 11.5161 | 2.0538 / 3.346 |
| js | fixed | 0 / 0 | 512† | 62419 | 4.1993 / 8.4392 | 0.2092 / 0.5144 / 2.0823 | 4.7166 / 6.0638 |
| js | mixed | 123 / 123 | 256 | 64598 | 4.1239 / 5.8675 | 0.1312 / 0.256 / 1.4245 | 4.6514 / 6.8271 |
| js | lines | 511 / 511 | 512† | 192488 | 48.0191 / 62.1455 | 0.3932 / 0.5209 / 1.7165 | 38.3707 / 42.9289 |
| js | cap8 | 511 / 511 | 8† | 122774 | 37.5541 / 41.6314 | 0.218 / 0.2637 / 0.4094 | 37.9874 / 45.7702 |
| js | edges8000 | 3811 / 129 | 512† | 102588 | 80.7599 / 103.2994 | 0.2625 / 0.9723 / 3.6702 | 84.1648 / 100.7777 |
| js | cap2048 | 3811 / 491 | 2048† | 406873 | 83.9771 / 94.1669 | 0.9858 / 1.2731 / 3.293 | 82.9984 / 97.0815 |
| js | skew128lines | 6597 / 209 | 512† | 111906 | 72.6072 / 90.0125 | 0.2274 / 0.2926 / 1.2458 | 60.5418 / 68.1972 |
| js | skew1 | 12721 / 3 | 1† | 1385 | 126.6544 / 143.8726 | 0.0063 / 0.0087 / 0.0514 | 129.4343 / 147.5176 |
| js | skew-k3 | 12721 / 211 | 512† | 111967 | 125.4628 / 145.1889 | 0.2515 / 1.034 / 4.833 | 130.0376 / 150.5443 |
| js | skew2048 | 12721 / 809 | 2048† | 443416 | 127.5807 / 156.4719 | 1.315 / 2.0654 / 4.3753 | 128.6118 / 155.9926 |
| js | skew-k128 | 12721 / 177 | 512† | 104342 | 121.2364 / 132.968 | 0.3334 / 0.4751 / 1.57 | 136.8148 / 160.6716 |
| wasm-gc | dense | 23 / 23 | 19 | 8374 | 0.335 / 0.5153 | 0.105 / 0.1356 / 0.1602 | 0.4531 / 0.776 |
| wasm-gc | pole-k128 | 23 / 23 | 250 | 56205 | 0.6717 / 0.9853 | 0.3921 / 0.5998 / 2.5418 | 1.0717 / 1.6615 |
| wasm-gc | fixed | 0 / 0 | 512† | 62419 | 1.3457 / 2.3015 | 0.3747 / 0.4711 / 1.6873 | 1.8085 / 2.637 |
| wasm-gc | mixed | 123 / 123 | 256 | 64598 | 1.3301 / 2.0842 | 0.3452 / 0.5149 / 1.1275 | 1.793 / 2.5391 |
| wasm-gc | lines | 511 / 511 | 512† | 192488 | 11.9955 / 14.0484 | 1.2063 / 1.7694 / 3.2335 | 13.34 / 14.9888 |
| wasm-gc | cap8 | 511 / 511 | 8† | 122774 | 12.1539 / 13.7841 | 0.6992 / 0.8212 / 2.3164 | 12.5096 / 14.2016 |
| wasm-gc | edges8000 | 3811 / 129 | 512† | 102588 | 35.9053 / 38.6074 | 0.6588 / 1.0487 / 2.7653 | 37.1658 / 40.7008 |
| wasm-gc | cap2048 | 3811 / 491 | 2048† | 406873 | 37.597 / 45.5257 | 2.5884 / 4.0487 / 4.711 | 39.0634 / 41.7534 |
| wasm-gc | skew128lines | 6597 / 209 | 512† | 111906 | 24.8452 / 30.3095 | 0.7378 / 0.8584 / 2.7947 | 25.9373 / 28.4491 |
| wasm-gc | skew1 | 12721 / 3 | 1† | 1385 | 52.9098 / 61.6822 | 0.0088 / 0.0105 / 0.0473 | 51.6242 / 59.4761 |
| wasm-gc | skew-k3 | 12721 / 211 | 512† | 111967 | 52.7343 / 64.837 | 0.7517 / 1.0442 / 3.2484 | 55.8551 / 65.3506 |
| wasm-gc | skew2048 | 12721 / 809 | 2048† | 443416 | 50.6424 / 55.6325 | 2.9604 / 4.5696 / 5.4445 | 59.5609 / 72.3937 |
| wasm-gc | skew-k128 | 12721 / 177 | 512† | 104342 | 66.4771 / 81.0135 | 1.1041 / 1.6895 / 5.2622 | 75.4019 / 92.9312 |

### 为什么设节点预算

- 前六组各 256 个形状。dense 是 16×16 稠密点，pole-k128 从北极查赤道等距点，fixed 从同一位置走固定索引。mixed 混合 128 点和 128 条线，lines 为 256 条反复跨越目标的线，共 1024 条边且零子树剪枝。cap8 只缩小事件预算。两组都保留 511 个完整节点，WASM-GC 序列化 P95 分别为 1.77 和 0.82 ms。edges8000、cap2048 是两条各 4001 点的长折线。
- [偏斜压力生成器](../scripts/trace-cases.mjs) 的 `skewRequest()` 生成用于偏斜树测试的 top-3 查询。256 条折线、7935 条边，加目标恰好 8192 个坐标。输入字符串 SHA-256 为 `a65568e297aab4f36e86ddce7f63ece198a838854b72da92340dea1770c3c007`。skew128lines 仅取前 128 条线。skew1、skew-k3、skew2048 固定 top-3 改事件预算，skew-k128 改为 top-128。
- 引入节点预算前，在同一台机器上用完整树测量序列化耗时，预热 15 次、测 80 次，JS 序列化 P50/P95 为 13.99/30.52 ms，WASM-GC 为 20.12/25.07 ms。完整输出 3145876 字节。即使删除全部框坐标，只保留空数组，节点对象仍需 1529919 字节。因此优先保留回放所需的完整决策、真实分支和坐标精度，省去未展开分支的后代。
- 引入节点预算后，同一 top-3 请求输出 211 / 12721 个节点、111967 字节，下降约 96.4%。全量访问 12721 节点、测试 7935 边、零剪枝。序列化 P50/P95 为 JS 0.25/1.03 ms、WASM-GC 0.75/1.04 ms。该输入主要成本仍是准备阶段，端到端 P50 分别为 130.04 和 55.86 ms。所有 ≤512 事件场景的序列化 P95 均低于 10 ms，JS pole-k128 有一次 11.52 ms 尾部样本。脚本不设机器耗时硬阈值，偏斜样例默认响应按 256 KiB 回归检查。
- 另用原始输入核验生成器字节，再按审计口径对前 64、128、192、256 条折线各预热 15 次、测 80 次。256 条时 JS 序列化 P50/P95 为 0.238/0.319 ms，WASM-GC 为 0.832/1.525 ms。四种规模下同一预算的响应范围为 111715 至 113099 字节。这是单独的历史抽样。上表使用 `bench-trace.mjs` 的默认预热和计时轮数。
- 最多 8000 块和 15999 个真实节点。回放表上限见上文。测试覆盖限额内的高负载分布，其他分布的负载可能更高。
- 默认请求的预算键探测并入已有深度扫描，遇到顶层转义仍保留数字原文。WASM-GC 同进程轮换对比，顺序为 M2.5 / 输出完整树 / 限制节点表。Index Lab 局部 256 点 400 次 P50 为 0.282 / 0.304 / 0.292 ms，8000 边普通请求 45 次为 7.40 / 7.58 / 7.31 ms，填空格至 2097152 字符的空批次 45 次为 4.33 / 6.88 / 5.00 ms。普通请求仍有一次完整深度检查。

## 从仓库复现

从仓库根目录运行以下命令，推荐使用与 CI 一致的 MoonBit `1.0.0-rc3+59b6157b9` 和 Node.js 24.19.0。
`audit-adaptive.py` 需要 Python 3.10 或更高版本。Unix 环境如无 `python` 命令，请改用 `python3`。
Native 需要 C 编译器和平台 SDK。Windows 可在已配置 MSVC 和 Windows SDK 的开发者终端执行，
Unix 环境将 `.\scripts\build-web.ps1` 换成 `sh scripts/build-web.sh`。

```powershell
moon check --deny-warn --target all
moon fmt --check
moon test --target wasm-gc --release
moon test --target js --release
moon test --target wasm --release
moon test --target native --release
moon run cmd/main --target wasm-gc

node scripts/test-normalize-bridge.mjs
.\scripts\build-web.ps1
node scripts/check-adaptive-bridge.mjs
node scripts/bench-adaptive.mjs --check-csv
node scripts/test-adaptive-archive.mjs
python -B scripts/audit-adaptive.py
node scripts/bench.mjs
node scripts/bench-trace.mjs

npm install --no-save playwright@1.65.2
npx --no-install playwright install chromium
node scripts/smoke-studio.mjs
node scripts/test-web-suite.mjs
```

- [桥接测试](../scripts/check-adaptive-bridge.mjs)默认在 JS 与 WASM-GC 上检查请求限制、轨迹前缀和[固定样例](m4b-trace.json)。每端覆盖 91 组基线输入，并检查关闭开关、单独指定预算等写法。只有更新样例时才使用 `--write-fixture`。
- [CI](../.github/workflows/ci.yml)重建两个引擎，逐一比较提交文件和重建文件的 SHA-256，再运行浏览器测试。构建脚本统一 JS 浮点字面量的精度和指数宽度，并检查每个值的二进制表示保持不变。
- 2026-12-17 的四个目标各通过 106 项测试。浏览器测试覆盖 WASM-GC、JS 降级与重连、4 个页面和 7 种视口。索引归档核对了 357 行、11,424 个答案和 72 行小集合对照，并检出 41 个归档变异和 26 个源码变异。

### 历史对照的范围

历史实验另行比较了两种早期引擎。若保留相应构建，可将 `MOONS2_BASELINE_DIR` 指向未加入轨迹的 M2.5 引擎目录，或将 `MOONS2_CANDIDATE_DIR` 指向输出完整树的早期引擎目录。目录中需包含 `moons2.js` 和 `moons2.wasm`。这两组构建未随仓库发布，常规回归测试无需设置变量。

完整树对照按左右子节点位置匹配原树，覆盖偏斜输入、8,000 条边、511/513 节点分界、根剪枝和只访问少量节点的查询。
偏斜输入的事件预算分别为 1、2、3、511、512、513、2,048。独立矩阵在每端核对 546 个输入、30,977 个事件。
另一次故障注入针对固定索引出队下界归零、折叠节点误标为叶、树完整性误报和转义键绕过，四项都被检出。这些独立实验未计入上述仓库测试数量。

## 跨请求索引复用的限制

目前没有跨请求句柄。每次请求独立建库，同批查询可复用一次索引，响应后释放可达引用，由运行时回收。硬上限为 **256 个形状**，1000 个独立点无法放入一次请求，不能用折线代替独立点或以归档性能代替实时结果。

若为连续拖动引入句柄，应限定在引擎实例内，以槽位加代际编号防止旧 ID 误用。建库失败不占槽，查询持只读索引，事件、堆、结果和临时字符串按次分配。先定活动槽数和总内存双重配额，再实测顶点、块、树、覆盖桶、祖先表和接触表的高水位。仅按形状数限制不足以控制内存。变更几何、覆盖参数或索引模式须重建。drop 后拒绝新查询，等在途查询结束再清空引用，重复释放不能误删复用槽。页面销毁、Worker 退出或引擎重连后句柄全部失效。测试需覆盖满额拒绝、交错释放复用、跨实例误用、长时间建删后内存平台期与结果对拍。运行时释放引用后进程占用未必立刻下降。
