# 导航投仪表（0.7.1）

0.7.0 把两段链路都打通了，主机测试全绿。0.7.1 修的是**实车上会直接看出来的三个故障**，
并补上唯一一段此前完全没有测试覆盖的代码。

## 修掉的三个故障

| 故障 | 0.7.0 行为 | 0.7.1 行为 |
|---|---|---|
| 路线停止更新 | `isStale` / `emptyListExpired` 只有测试在读，生产代码从不检查时间 → 导航 App 崩溃或被划掉后，**仪表永久挂着最后一个箭头和距离** | `activeManeuver` / `forwardableManeuver` 先查 `isStale`；`staleRouteSeconds` 从 30 降到 15（正常导航每几秒就更新一次） |
| 重新规划 | iOS 连发空 `maneuverList` 时**立即隐藏**，仪表每闪一下 | 空列表在 `emptyListGraceSeconds = 3` 内保留上一个箭头，过期才清除 |
| 第二次导航 | 路线结束后缓存不清、不重发 `0x5200` → 新路线 index 撞上旧残留，**仪表显示上一条路线的箭头和路名** | 收到 `endsRoute` 状态时 `routeState.reset()`；重新进入 `routeSet` 时重发 `0x5200`；机动缓存按声明容量 6 封顶 |

第三个最要紧：它正好违反这个版本自己定的「箭头画错比不画更糟」。

## 补上的测试覆盖

0.7.0 的 18 个 `RouteGuidanceTests` 测的是解析器和缓存，**没有一个测过「iAP2 数据 → CarLife 消息」这一步**。
`RouteGuidanceBridge.swift` 那 60 行是整条链路上唯一的转换代码，`run_carplay_tests.sh` 只编译
`Core/`，`Engine/` 根本不在编译目标里 —— 所以「855 个测试通过」这个数字**不含桥接层**。

0.7.1 新增 `Tests/LocalCarPlayTests/RouteGuidanceBridgeTests.swift`（21 个测试），覆盖：
距离回退链、roadName 优先级、显式 0 距离、每一种拒绝原因、宽限期、缓存上限、
路线切换不继承旧箭头、掉头方向、环岛族、表外值不猜。

构建上把 `CarLifeKit/Navigation.swift` + `Proto.swift` 编成一个纯 Foundation 的 `CarLifeNavi`
模块再链进测试，不需要 AVFoundation / VideoToolbox。App 目标里桥接层用
`#if canImport(CarLifeNavi)` 保持单模块编译不变。

**变异测试**：把每个修复逐个改回 0.7.0 的行为，确认都有测试失败。
第一次跑发现 `isStale` 的桥接层检查是冗余的（state 层已经查了），测试照样通过 —— 于是补了
state 层断言，现在这个 bug 由 3 条断言钉住。

## 上车一次跑清的诊断

0.7.0 只打 `路线更新`，看不出「为什么仪表没反应」。0.7.1 加了：

| 日志 | 回答的问题 |
|---|---|
| `route_source_detected source=<名字> supports=<bool>` | 是不是高德？它有没有 opt-in 路线引导？ |
| `maneuver_unmapped reason=<Refusal>` | 到底卡在哪一步（每种原因只打一次） |
| `路线机动 … junction= angles= exitAngle= drivingSide=` | 机动层完整字段，含高德不给 angle 的情况 |
| `navi_refused reason=not_subscribed` | 车机没订阅（限频一次，不是每秒一条） |
| `maneuver_type_histogram` / `maneuver_type_unmapped` | 会话结束时打印类型分布，一次看清哪些落进不映射的 8/9/17/51/255 |

App 卡片同步显示拒绝原因（橙色提示），不再只显示一个空仪表。

## 其他修正

- `handleDataSubscribeStop` 补 `authenticated` 守卫：未认证的 stop 不再向 UI 宣布「车机已停止接收」一个从未开始的订阅。
- `stop()` 里发 `0x5203` StopRouteGuidanceUpdates：iOS 不再为一个已停止的配件继续推送 0x5201/0x5202。

## 第三方导航 App 的已知差异

`route_source_detected` 的 `supports` 字段是判断依据。三种结果：

| 现象 | 含义 |
|---|---|
| `supports=true` + `navi_forwarded` 递增 | 全链路通 |
| `supports=false` | 该 App 没实现 `mapTemplateShouldProvideNavigationMetadata:`，协议层无解，换 Apple 地图 |
| 有机动但 `maneuver_unmapped` | 发了数据但类型落在不映射的 8/9/17/51/255 |

**高德地图（AMap）支持路线引导**，有逆向分析和多个品牌车主实测支持，但它走私有 KVC 路径，
需要两个开关：高德内「车道级导航」，以及 iOS 设置 → 通用 → CarPlay 车载 → 本车 →「仪表盘显示导航」。
已知的两处偏离：它的 `junctionType` 恒为 0 且不提供 angle（所以没有角度消歧兜底）；
它的 icon-ID 转换与百度不同，因此 CP28/29/30 的环岛语义**在拿到实车 type 分布前不改**
—— 现在改是猜。`maneuver_type_histogram` 就是为了拿这组数据。

## 本版没做的

- `time` 字段仍恒为 0：iOS 只给到目的地的 `timeRemaining`，不是到下一机动点。等仪表确认能亮之后再决定是否按距离比例估算。
- `totalDistance` 仍用全程剩余（官方定义是「到下一引导点的总长」），语义可能不准，同上等实车确认后再调。
- 没有实现 `0x00010047` 电子眼：编码器和门控都在，但 iAP2 0x5201/0x5202/0x5204 里没有电子眼字段，不伪造数据。
- 整幅地图进不了仪表：Apple 从不发机动图片，仪表只能显示车机自己画的箭头。
