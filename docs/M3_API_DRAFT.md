# M3 球面几何接口草案（尚未实现）

以下 JSON 是手算的接口示例。当前引擎未导出 `polyline_query` 和 `polygon_boolean`，网站也未提供这两项操作。已实现的形状查询见 [`shape_query` 接口说明](M4B_TRACE.md)。

建议沿用 JSON 字符串进出、`ok` 分支和 `[经度,纬度]` 度制，范围分别为 ±180、±90。原生坐标数组相邻点间走单位球面短大圆弧。经度 ±180 为同一点，极点忽略经度。角度和弧长用 rad，乘 6371.01 得 km，面积用 sr。拒绝非有限数、非法坐标、相邻对跖点和不合法环，错误示例为 `{"ok":false,"error_code":"InvalidInput","error":"antipodal edge"}`。输入、交点和输出各需独立预算，超限返回 `ResourceLimit`，不得静默丢片。具体上限待实测。

## polyline_query

`coordinates` 必传，`point` 和 `clip_polygon` 可选。下例在赤道上，裁剪框的两条竖边分别经过 −1° 和 2°。

```json
{"coordinates":[[-2,0],[0,0],[4,0]],"point":[1,1],"clip_polygon":[[[-1,-2],[2,-2],[2,2],[-1,2],[-1,-2]]],"boundary":"closed"}
```

```json
{"ok":true,"length_radians":0.10471975511965977,"length_km":667.1706070649036,"nearest":{"coordinates":[1,0],"distance_radians":0.017453292519943295,"edge_id":1,"t_edge":0.25,"t_line":0.5},"clips":[{"coordinates":[[-1,0],[0,0],[2,0]],"t_start":0.16666666666666666,"t_end":0.6666666666666666}]}
```

- `edge_id` 按输入段从 0 起，最近点限于闭短弧，垂足越界取端点。等距取最小段号再取最小局部参数。`t_edge` 为段首到投影的弧长除以段长，`t_line` 为累计弧长除以全长，均在 [0,1]。重合段用 0，保留原编号。全零长度或单点按点查询，两个参数为 0，单点 `edge_id=-1`。空线长度 0，最近点 `null`，裁剪为空。
- 未请求的字段省略。投影针对原线。裁剪返回原方向、按全线参数排序的连续正长度片段，保留中间顶点，`t_start/end` 取原线参数。孔内排除，`closed` 默认保留共边，`open` 排除共边。切点不单独造线，开放端点用交点坐标表达片段极限，不能用端点是否列出来判断包含性。

## polygon_boolean

`a`、`b` 和上面的 `clip_polygon` 均为一组闭环，外环在前，后续是孔。支持 `union`、`intersection`、`difference`（A 减 B）、`symmetric_difference`。下例两个球面八分区只有北极点的经度写法不同。

```json
{"operation":"difference","a":[[[0,0],[90,0],[0,90],[0,0]]],"b":[[[0,0],[90,0],[90,90],[0,0]]]}
```

```json
{"ok":true,"polygons":[],"area_a_sr":1.5707963267948966,"area_b_sr":1.5707963267948966,"area_sr":0,"delta_a_sr":-1.5707963267948966,"geojson":{"type":"Feature","geometry":null,"properties":{}}}
```

- 建议先限定为面结果。半开边界用于共享边归属，求面后闭合其边界，点接触或共边交集不生成零面积环。`delta_a_sr = area_sr − area_a_sr`。自交、孔穿壳、孔相交或外置先拒绝。大于半球的补集、全球需另定显式表示，未定前拒绝歧义请求。
- `polygons` 为多面数组，每面按外环、内环返回球面坐标。让面内位于有向边左侧，外环逆时针、孔顺时针，闭合一次，规范起点和组件顺序。GeoJSON 另作折线细分、日界线切割、极区封口和孔重归属，非空 `geometry` 用 Polygon/MultiPolygon。面积基于球面结果计算。

## 必测反例

1. [179°,0°] 到 [−179°,0°] 长 2°，日界线投影参数 0.5。跨线孔、北极帽切图后做包含性回查，不能连出 358° 长边或丢孔。
2. 重复点、反向折返、共享顶点等距、垂足落在延长线、近对跖与精确对跖分开测。反转非退化无并列线段后全线参数应为 `1−t`。
3. 穿孔得到两段，切角得到零段，沿孔边按开闭模型裁决。相同面差和异或为空，互换 A/B 检查差集方向。对有孔、相离、嵌套、共边及极区案例验证并交面积和等于两输入面积和，跨 JS/WASM-GC 与独立参考交叉核验。

设计参考包括 [S2Polyline 的投影与弧长参数](https://github.com/google/s2geometry/blob/master/src/s2/s2polyline.h)、[S2BooleanOperation 的边界模型](https://github.com/google/s2geometry/blob/master/src/s2/s2boolean_operation.h) 和 [RFC 7946 的日界线切割约定](https://www.rfc-editor.org/rfc/rfc7946.html#section-3.1.9)。以上字段与退化规则是 MoonS2 提案。
