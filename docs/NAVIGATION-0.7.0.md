# 导航投仪表（0.7.0）

## 目标

把 iPhone 的路线引导（Apple 地图等）转成 CarLife 转向信息，发给本田 CONNECT 3.0
车机，让仪表显示转向箭头、下一路口距离和道路名。

**整幅 CarPlay 地图不会进仪表。** Apple 从不在 iAP2 里发机动图片，仪表只能显示车机
自己根据 `nextTurn` 画的箭头。这是协议决定的，不是本实现的取舍。

## 两段链路

| 段 | 协议 | 本版状态 |
|---|---|---|
| iPhone → 本 App | iAP2 `0x5200`/`0x5201`/`0x5202`/`0x5204` | 已实现并有主机测试 |
| 本 App → 车机 | CarLife `0x00010030` 等 | 已实现并有主机测试 |
| 车机 → 仪表 | Honda 私有转发 | **未验证**，需实车 |

## 第一段：iAP2 路线引导

### 识别消息必须声明

`0x1D01` 现在带三处新增，缺任何一处 iPhone 都不发路线数据：

- 参数 `30` = `RouteGuidanceDisplayComponent`，**9 个内层 TLV 全部发送**。
  只发 5 个的短版本能让 `0x5201`/`0x5202` 工作，但 iOS 会静默拒绝 `0x5204`
  车道引导，因为车道容量 TLV 的编号会错位。
- 参数 `6`（本配件发送的消息）加入 `0x5200`、`0x5203`。
- 参数 `7`（本配件接收的消息）加入 `0x5201`、`0x5202`、`0x5204`。

`0x0010` 这个组件 ID 在识别参数、`0x5200`、`0x5203` 里必须一致。

### 订阅

识别完成（`0x1D02`）后发送 `0x5200`：组件 ID + 三个空 TLV
（`SourceName`、`SourceSupportsRouteGuidance`、`SupportsExitInfo`）。
随后在 2/4/6/8/10 秒重试，直到收到第一条真实路线消息 —— 导航 App 可能要等有路线
才开始推送。

### 解析要点

- `0x5201` 的参数 `0x0D` 是**有序**机动索引列表，第一个元素是当前机动。
- `0x5202` 每个机动**只发一次、从不重发**，所以必须按 `index` 缓存。
- `0x5204` 的车道窗口可能**先于**让它生效的 `0x5201` 到达，所以全部缓存、延迟解析，
  不假设到达顺序。
- 参数 ID 允许重复（`0x0A` 路口角度依赖这一点），因此用有序数组而不是字典。
- 不认识的参数记录 ID 和长度后跳过，不重新解释。

### 关键门控

`0x5201` 参数 `0x14 SourceSupportsRouteGuidance` 为 `0` 表示**当前导航 App 不提供
路线引导**。这不是故障：Apple 地图会发，Waze 的部分版本不会发（它没有实现
`mapTemplateShouldProvideNavigationMetadata:` 委托）。此时显示中性状态，不报错。

## 第二段：CarLife 转向信息

### 订阅握手（不能跳过）

车机不订阅就什么都不显示。顺序固定：

1. 收到 `0x00018043`（车机询问）→ 回复 `0x00010044`，
   每个模块带 `supportFlag = true`。
2. 收到 `0x00018045`（车机开始）→ 发送 `0x00010026` MODULE_STATUS
   （`moduleID = 2`，`statusID = 1`），之后才允许发送引导。
3. 收到 `0x00018046`（车机停止）→ 停止发送，MODULE_STATUS `statusID = 2`。

模块 ID：`0` = 简易诱导，`1` = 辅助诱导（电子眼）。

### 引导消息

`0x00010030` NAVI_NEXT_TURN_INFO，6 个字段**全部 required**：

| 字段 | 类型 | 单位 |
|---|---|---|
| 1 `action` | int32 | 1 显示 / 2 更新 / 3 隐藏 |
| 2 `nextTurn` | int32 | 转向类型，**从 1 开始，0 非法** |
| 3 `roadName` | string | 下一引导点道路名 |
| 4 `totalDistance` | int32 | 米 |
| 5 `remainDistance` | int32 | 米 |
| 6 `time` | int32 | 秒 |

proto2 的 `IsInitialized()` 缺字段会整条丢弃，所以每条都发全 6 个字段。

## 转向类型映射

Apple 的 `ManeuverType`（0…53 + 255）映射到 CarLife 的 `nextTurn`：

| Apple | CarLife |
|---|---|
| 1 左转、20 路口尽头左转 | `Turn_Kind_Left` (0x07) |
| 2 右转、21 路口尽头右转 | `Turn_Kind_Right` (0x03) |
| 0、3、5、11 | `Turn_Kind_Front` (0x01) |
| 13、22、49、52 | `Turn_Kind_Left_Front` (0x08) |
| 14、23、50、53 | `Turn_Kind_Right_Front` (0x02) |
| 47 急左 | `Turn_Kind_Left_Back` (0x06) |
| 48 急右 | `Turn_Kind_Right_Back` (0x04) |
| 4、18、19、26 掉头 | 靠左行驶 → 左后；靠右行驶 → 右后 |
| 6、7、28…46 环岛 | `Turn_Kind_Ring` (0x0E) |
| 15 / 16 | 上渡轮 (0x0F) / 下渡轮 (0x10) |
| 10、12、24、25、27 到达 | `Turn_Kind_Front` (0x01) |
| **8、9、17、51、255** | **不映射，不转发** |

匝道、渡轮换乘、高速变更本身不带方向，Apple 的类型也区分不出来。
**箭头画错比不画更糟**，所以这五类直接不转发，仪表保持原状。

## 本版没做的

- 没有抓取或伪造任何导航数据；没有发送模拟导航。
- 没有把整幅地图或 CarPlay 画面送进仪表。
- 没有发送 `MEDIA_INFO`（0x00010035）；歌词与歌名仍走原厂蓝牙链路。
- 没有实现 `0x5204` 车道引导到车机的转发（已解析并缓存，但 CarLife 侧无对应字段）。
- 没有实现 iAP2 文件传输会话（专辑封面）。

## 实车验收清单

1. 手机先启动本机 CarPlay，用 Apple 地图开始一条路线。
2. App「仪表歌词与导航」卡片应显示来源、当前道路、距下一路口距离、
   机动类型和映射结果。
3. 连上车机后，日志应出现 `navi_subscribe_requested` → `navi_subscribe_started`。
4. 仪表应出现转向箭头和距离；日志 `navi_forwarded` 计数递增。
5. 若日志有 `navi_subscribe_requested` 但没有 `navi_subscribe_started`，
   说明车机询问了但没有开始接收，需要抓车机端日志。
6. 若完全没有 `navi_subscribe_requested`，说明 Honda 车机没有发起订阅，
   仪表链路在车机固件侧未开放。
7. 到达或取消路线后，仪表卡片应清除。
