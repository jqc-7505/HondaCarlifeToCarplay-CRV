# 0.7.4（13）：长时间连接与锁屏稳定性

## 这次修的三个故障

### 1. 锁屏／切 App 后「本机监听失败：-65569 DefunctConnection」

`NWListener` 在进程被 iOS 挂起或重排网络时会报 `-65569 DefunctConnection`。
旧版把它当致命错误：`carplay_source_failed` → `onReadyChanged(false)` →
`ProbeModel` 直接 `stop()`，把已经连好的 CarLife 七通道一起拆掉。
日志里 11 次 `local_preview_suspended background_keepalive=false` 之后紧跟一次
`DefunctConnection`，就是这个链路。

现在：

- 监听器失败时**原地重建监听器**，已建立的 CarPlay 控制／视频／事件连接全部保留，
  不需要用户再点一次「连接 CarPlay 车载」。重建预算 8 次，日志记
  `carplay_listener_lost` / `carplay_listener_recovered`。
- 回到前台时调用 `reviveIfNeeded()`：iOS 可能直接拆掉监听器而**不投递** `.failed`，
  只等回调会一直等到死。
- 监听端口不变时不再重跑配件握手，避免 0x4301 重发风暴。

### 2. 连接久了会断连

- **车机侧**：`SO_KEEPALIVE` 默认两小时才探测一次。现在显式设
  `TCP_KEEPALIVE=15s`、`TCP_KEEPINTVL=10s`、`TCP_KEEPCNT=4`，空链路约一分钟内失败。
- **会话侧**：每秒 keepalive（131074）连续 3 次写失败即判定链路已死，
  日志 `link_lost reason=keepalive_refused`，结束会话并回到监听。
  旧版会留下一个看起来活着、实际收不到画面的会话。
- **画面侧**：长时间行驶不再只在开头请求一次关键帧。`streaming` 状态下每 5 秒
  请求一次 IDR，车机丢一帧后有可恢复的关键帧。
- **重连**：会话结束后服务器发布「正在等待重新回连」并**恢复 UDP 发现**。
  旧版在会话认证期间暂停发现，掉一条通道后 UI 就一直空等。
- 关键帧刷新只在真正在推流（`sent > 0`）时触发，不会给静止画面空转。

### 3. 一次手机侧停止不再连坐车机

`LocalCarPlaySource` 现在把停止原因结构化，并按预算自动重启：

| 原因 | 处理 |
|---|---|
| 监听失败／端口丢失／启动失败／控制连接关闭／视频结束／Wi-Fi 换地址／配件超时／配件传输失败／60 秒无画面 | 自动重启，延迟 1.5 / 3 / 6 / 12 / 20 / 20 秒，最多 6 次 |
| iOS 拒绝配件认证或识别、缺少配件身份、没有 Wi-Fi 地址 | 立即停止并说明原因（重试也改变不了） |

- 收到真实画面（`carplay_first_real_video`）即清零预算。
- 重启期间**不调用** `onReadyChanged(false)` / `onStopped()`，所以车机连接、已协商
  分辨率和导航订阅都不受影响；`ProbeModel` 看到 `isRecovering` 就不会 `stop()`。
- 画面回来后 `ProbeModel` 用**已协商的尺寸**重新挂上编码器，不用等新握手。
- Wi-Fi 地址变化不再判死：重启后接受手机当前所有 `en0` 地址。

### 后台行为

「后台保持」仍默认关闭（需要系统 `audio` 后台模式与静音保活，实车未验证）。
开启后切到后台时只暂停**手机预览**，转码桥继续向车机出图；
旧版无条件挂起预览，随后被系统挂起，正是 DefunctConnection 的来源。

## 已验证与未验证

桌边已验证：恢复策略（预算、退避、原因分类、描述文案）、拒绝写入分类、
keepalive 看门狗、关键帧刷新间隔、掉线原因文案；主机测试 1038 断言通过；
CarPlay 核心 83 项通过；TCP + UDP 真实回环集成通过；视频桥
`PASS H264_1280x720_TO_640x480`；设备 arm64 Release 编译成功。

**未验证（需实车）**：iOS 真实挂起后监听器是否按预期重建、锁屏 30 分钟以上
是否仍出图、Honda 车机掉线后是否真的自动回连、「后台保持」在实车上的效果。

## 可复现命令

```sh
./scripts/run_tests.sh
./scripts/run_carplay_tests.sh
./scripts/run_transport_integration.sh
./scripts/run_video_bridge_test.sh
python3 -m unittest discover -s Tests/Python -v
DERIVED=/tmp/xingge-074 ./scripts/package_ipa.sh
```

原始哈希、差异与独立副本回滚记录见 `artifacts/v0.7.4/VERIFICATION.txt`。
