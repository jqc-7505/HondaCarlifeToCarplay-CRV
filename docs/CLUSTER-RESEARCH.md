# 本田型格仪表信息链路核对

## 原厂仪表确实有导航引导

广汽本田《23款4门汽油型格用户手册》在驾驶员信息界面章节说明导航的
“转折点导向”，并区分指南针、转向引导与音响信息。这与用户观察到的
原车百度导航提示一致，而不是证明任意第三方视频都能显示在仪表。

来源：[广汽本田原版手册](https://media.ghac.cn/s/article/manual/user/integra/23%E6%AC%BE%204%E9%97%A8%E6%B1%BD%E6%B2%B9%E5%9E%8B%E6%A0%BC%20%E7%94%A8%E6%88%B7%E6%89%8B%E5%86%8C.pdf)，相关章节第123／137页。

## 两条数据路线分开

| 路线 | 已知事实 | 本版状态 |
|---|---|---|
| 汽水 → 原厂蓝牙媒体信息 → 车机／仪表 | 用户确认歌名歌手已有显示，汽水蓝牙歌词开关已开 | 保留该路线；逐句歌词的仪表刷新待单独实车确认 |
| CarPlay → 本 App → CarLife 元数据 → Honda 仪表 | 公开参考实现存在导航和媒体消息 | 只有功能表诊断；未注入导航，也未证明 Honda 转发 |

公开参考实现中，CarLife MEDIA_INFO (0x10035) 包括 source/song/artist/album 等字段；
NAVI_NEXT_TURN_INFO (0x10030) 包括 action/nextTurn/roadName/totalDistance/remainDistance。
逐句歌词并不是已核实的独立 CarLife 歌词字段。

参考：[消息结构](https://github.com/FF1239/Limo-carlife/blob/main/core-carlife/src/main/kotlin/com/diplay/carlife/core/CarLifeMessages.kt)。

iAP2 的公开消息目录含 StartNowPlayingUpdates / NowPlayingUpdate 和
StartRouteGuidanceUpdates / RouteGuidanceUpdate / RouteGuidanceManeuverUpdate。
消息 ID 存在不等于本机当前认证身份、各导航 App 或 Honda 车机都支持它们。
本版不改变已验证的 iAP2 识别清单去试发未知导航指令。

参考：[iAP2 参考实现](https://github.com/FF1239/Limo-carlife/blob/main/shared/src/main/java/com/shilapi/xcertplay/iap2/message/Iap2Messages.kt)。

## 为什么不拿 MediaPlayer 的 default 当全局歌词来源

Apple 将 MPNowPlayingInfoCenter 定义为设置“本 App 播放内容”的信息对象，
它不是一个读取汽水、导航等其他 App 全部私有数据的通用入口。
本版不发布假媒体信息去覆盖汽水，也不把静态歌名滚动当成逐句歌词。

来源：[Apple MPNowPlayingInfoCenter](https://developer.apple.com/documentation/mediaplayer/mpnowplayinginfocenter)。

## 下一次实车需要的证据

1. 只连原厂蓝牙时，仪表是逐句变更歌词，还是只滚动歌名。
2. CarLife 接入后，这一行为是否变化。
3. 车机真实回传的键码和 0x18052 功能表（已加入日志与界面）。
4. 原车百度导航显示的元素：箭头、下一路口距离、道路名，还是地图画面。

根据实际回传再对接数据字段；本版没有据未知枚举猜测转弯方向。
