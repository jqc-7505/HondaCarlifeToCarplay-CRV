# 0.7.5（14）：首次启动本机 CarPlay 黑屏回归

## 根因与手机证据

0.7.4 的 `LocalNativeReceiver.start()` 把 `listeningPort` 预先设成配置端口（通常 7000），
但这个字段在 `.ready` 分支表示的是“已通知配件握手的端口”。第一次监听真的绑定到
7000 时，`listeningPort != actual` 为 false，导致 `onListening` 一次也没被调用。
`LocalCarPlaySource` 依靠这个回调启动 `SameDeviceProbe`，因此收不到真正的 CarPlay 视频。

从手机读取的 0.7.4 日志显示：

```text
app_version=0.7.4 mode=wireless source=local_carplay
carplay_source_start size=1280x720 fps=30 channel=36 audio=phone
carplay_listening ... port=7000
carplay_listener_recovered port=7000
```

这一轮没有创建配件端点或收到 CarPlay 控制连接。首次启动误记为恢复，与代码缺陷一致。
日志原件保存在 `artifacts/v0.7.5/phone-before.log`，SHA256 写入验证记录；没有改写原日志。

## 修复范围

- `listeningPort` 从 nil 开始，只在监听真正就绪后记录实际端口。
- 第一次 `.ready` 必须通知配件握手；只有同一轮已经通知过的相同端口才能抑制重复通知。
- 停止后再次启动，即使复用同一个端口也要重新通知。
- `reviveIfNeeded()` 不再将尚在 `.setup` 的监听器判为死亡；仅缺失、失败或取消时重建。
- 新增 `carplay_listener_advertise initial=true` 和 `carplay_accessory_probe_start` 日志，
  以区分“监听已绑定”“已触发配件握手”和“真实视频到达”。
- 本版没有扩展锁屏能力，也没有改变 Wi-Fi、代理、导航或蓝牙音频设置。

## 新的回归测试

`scripts/run_local_receiver_integration.sh` 直接编译生产的 `LocalNativeReceiver.swift`、
`Network.framework`、RTSP 解析器和媒体引擎。测试仅以进程内临时存储替代 Keychain
持久化，避免写入电脑上的配对资料。

它验证首次配置端口通知、真实 TCP/OPTIONS 200 响应、控制连接通知、健康监听器反复
前台恢复不重复通知、同端口新一轮重新通知、启动中的监听器保持、临时端口通知以及
端口被占用后的实际端口回退。电脑自身 AirPlay 常占用 7000，因此夹具先取得空闲的
非零端口再作为首选端口，避免只测到回退分支而漏掉这次回归。

同一夹具对 0.7.4 冻结副本复现：

```text
FAIL first_ready: listener_ready=1 callback_count=0 expected=1
```

修复版通过：

```text
RESULT: LOCAL RECEIVER STARTUP INTEGRATION PASSED
```

这些结果证明接收器实际启动路径恢复，不等于 iPhone 已经渲染出 CarPlay 桌面。
完整输出、退出码、构建、签名、安装及独立副本回滚见
`artifacts/v0.7.5/VERIFICATION.txt`。

## 桌边确认

1. 确认版本为 0.7.5（14），继续使用当前桌边 Wi-Fi，无需去车旁。
2. 点“启动本机 CarPlay”；系统出现“连接 CarPlay 车载”时点“连接”。
3. 确认手机出现真实 CarPlay 桌面。若仍是黑屏，直接分享右上角完整日志，
   核对 `carplay_accessory_probe_start`、`carplay_control_connected` 与
   `carplay_first_real_video` 分别是否到达，不以监听就绪冒充画面已恢复。
