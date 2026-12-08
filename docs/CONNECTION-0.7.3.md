# 0.7.3（12）：热点自动发现与 USB 配件匹配

## 这次已修改的部分

- 无线默认开启「自动寻找车机（无需 IP）」；旧版保存的手动地址不会覆盖自动模式。
- 使用 `NWPath.gateways` 报告的真实 Wi-Fi 网关作为优先目标，而非唯一目标。
  旧版 `ProbeModel.start()` 把网关填入 `targetAddress`，意外同时关闭了同网段兜底
  和来自其他局域网地址的 UDP 查询应答。
- 每 2 秒最多探测 32 个候选地址，加 1 个优先网关；`/24` 网络的一轮最多 8 批，
  不局限于 `.1` 或前 8 个地址。排除本机、子网地址和广播地址。
- 每轮从当前 Wi-Fi 地址和掩码生成计划；网关晚到、网关改变或换热点时更新计划，
  保留 TCP 监听器。更宽的网络最多覆盖手机所在 `/24` 加实际网关，不扫描整个 `/16`。
- 状态区显示候选探测进度及真实车机回连地址；探测发出不算握手成功。
- USB 声明补入大小写严格匹配的 `com.baidu.CarLifeVehicleProtocol`，并先尝试它。
  该名字见 Microchip 官方《MPLAB Connect Configurator GUI User Guide》
  DS50002634D，33 页图 3-47：
  [Microchip 文档](https://ww1.microchip.com/downloads/en/DeviceDoc/MPLAB-Connect-Configurator-GUI-User-Guide-50002634D.pdf)。
  这证明它是有公开依据的候选，不证明本车固件一定报告它。
- 从百度 App 返回本 App 时重新扫描配件；日志分别记录零配件、未匹配协议、
  会话打开失败、会话已打开及后续握手。`EASession` 尝试顺序只影响本 App，
  不控制 iOS 插线时自动打开哪一个 App。

## 下次上车合并验收

1. 确认 App 版本是 **0.7.3（12）**。先停止本机 CarPlay；如需切 App 或锁屏，
   在连接偏好里打开「锁屏／后台继续运行」，然后再启动本机 CarPlay。
2. 车机打开热点，iPhone 在系统设置中加入它。本机 CarPlay 的 Wi-Fi 名称、密码、
   频段与信道使用这个热点的信息，不沿用桌边网络。
3. 先确认手机有真实 CarPlay 预览，再选择 **Wi-Fi 无线**，保持「自动寻找车机」开启，
   点「连接车机」。车机打开 CarLife；若询问手机类型，选安卓。保持 App 前台等待约一轮
   探测时间；候选计数走完仍等待时，记录的是没有车机回连，而不是已经连接。
4. 测 USB 时先停止无线连接，选择 **USB 有线**，点连接后插入 CarLife 数据口。
   若确认弹窗后打开百度 CarLife+，先断开百度已有的车机连接，再返回型格CarLife，
   重新插拔。弹窗写着哪个 App，就是哪个 App 的授权；它与本机「连接 CarPlay 车载」
   弹窗是不同阶段。若仍跳百度且 `wired_scan count=0`，该轮没有拿到可通信配件，
   不把它计作 USB 成功。
5. 车机实际显示画面后，再检查触控、方向盘左右键、汽水蓝牙歌词和仪表导航。
   无论成功或失败，结束前从右上角分享完整日志；日志不记录 Wi-Fi 密码。

## 已确认与待实车确认

桌边验证包括协议匹配、自动发现计划、UDP 发现应答、七通道 TCP 握手/视频/停止重启、
视频缩放及 CarPlay 核心测试。它们不替代 Honda CONNECT 3.0 的实车回连、配件打开、
仪表转向与歌词验收。无车机回连时，认证/导航映射配置不是当前的首个失败阶段。

OpenXPlay 官方 [CarLife 说明](https://openxplay.com/carlife) 当前明确该模式仅支持无线；
其「连接 CarPlay 车载」弹窗用于启动手机本机 CarPlay，不是 USB 成功证据。
本版未调整代理配置，也未修改导航、歌词或方向盘的既有转发逻辑。

## 可复现命令

```sh
./scripts/run_tests.sh
./scripts/run_carplay_tests.sh
./scripts/run_transport_integration.sh
./scripts/run_video_bridge_test.sh
python3 -m unittest discover -s Tests/Python -v
DERIVED=/tmp/xingge-073 ./scripts/package_ipa.sh
```

原始哈希、修改差异、签名安装及独立副本回滚记录在 `artifacts/v0.7.3/VERIFICATION.txt`。
