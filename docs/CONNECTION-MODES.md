# 有线 / 无线连接（0.4.0）

两条链路均保留，首页选择其一。选择会保存；运行中切换时先关闭旧链路、编码器和定时器，再启动新链路。停止后的旧回调或视频帧通过 generation 校验丢弃。

## USB 有线

1. 首页选「USB 有线」，点「启动连接」。此时不创建 Wi-Fi 发现或 TCP 监听。
2. iPhone 插入车机支持 CarLife 的 USB 数据口，车机打开 CarLife。
3. 若 iOS 显示本 App 想与车机通信，点「允许」。若提示中的名称是「百度 CarLife+」，那是在给百度 App 授权，不代表本探针已连接。系统可能复用此前授权，因此每次插线不一定都弹窗。
4. 首页依次显示实际握手阶段。右上角分享完整日志。

USB 协议从 Info.plist 声明和 EAAccessory.protocolStrings 的交集中选择。已有协议候选保留，但未由真车日志确认的字符串不算“已适配”。EASession 打开成功与 CarLife 握手成功也分别记录。

## Wi-Fi 无线

1. 车机开热点，iPhone 在「设置 → 无线局域网」加入该热点。
2. 首页选「Wi-Fi 无线」，点「启动连接」，车机打开 CarLife。
3. 若已知车机实际 IP，可填入车机 IP 后点重新连接；留空时仅进行有限的同网段单播探测。
4. 本模式不打开 USB 配件会话。仅有车机热点功能，并不能证明固件开放了无线 CarLife，需要实测。

免费账号用系统设置手动加入热点即可，自动加入不是连接前提。

## 本次修复

- USB 改为事件驱动输入/输出，只有输出可写时才处理部分写；不忙等、不阻塞主线程，发送积压最多 2 MiB。
- USB 每秒执行协议 tick，补齐延后认证结果和保活；写入停滞 4 秒或握手 30 秒报告具体阶段并释放会话，同一配件最多尝试 10 次。
- 插拔、停止和重启均释放流、通知、定时器、队列与解码器。
- 无线阻塞 recv 移到独立 reader；七通道、协议 tick 与视频写入不再被控制通道的读取堵住。
- 无线监听中途失败时释放已打开的端口；写入有超时和 SIGPIPE 防护。
- 发送统计来自实际完成的写入，不再以“交给发送函数”冒充已发帧。

## 仍待真车确认

本包的画面源仍为测试彩条和触控回显，不是完整 CarPlay 桌面。通信弹窗、配件会话、CarLife 握手、H.264 输出以及 CarPlay 画面源是不同阶段。

“60%”不是协议消息号。之前把进度条直接归因于 CONNECT_TYPE 过早；字段已修正为 USB=2 / Wi-Fi=5，但失败原因仍应由 `rx id=`、`phase_changed`、`wired_open_failed` 和错误记录确认。

本机测试可证明模式隔离、帧拆包、部分写、七 TCP 通道、保活和停止重启；本田 USB 的真实协议名称、授权弹窗和车机端视频输出依赖真车日志。

## 开发验证

```bash
./scripts/run_tests.sh
./scripts/run_transport_integration.sh  # 本机 loopback 车机夹具，不连接真车
./scripts/package_ipa.sh
```

## Apple 资料

- [EASession](https://developer.apple.com/documentation/externalaccessory/easession)
- [EASession 初始化](https://developer.apple.com/documentation/externalaccessory/easession/init(accessory:forprotocol:))：同一配件/协议组合同时只有一个会话。
- [protocolStrings](https://developer.apple.com/documentation/externalaccessory/eaaccessory/protocolstrings)：使用配件实际报告的协议，未完成配件认证时列表可能为空。
- [输出流事件](https://developer.apple.com/library/archive/documentation/Cocoa/Conceptual/Streams/Articles/WritingOutputStreams.html)
