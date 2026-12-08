# 0.8.4（21）：USB v2 握手修正

## 本次实车日志确认的边界

输入：用户提供的 0.8.3 实车日志（未提交，路径已隐去）。

- 16:09:19 本机已显示真实 CarPlay 视频；USB 配件会话打开并收到 `98305`（HU_VERSION）。
- App 将 `65538`（VERSION_MATCH，`08 01`）排入发送队列。车机随后每约 3 秒重发版本。
- 16:10:12 握手在 `version_matched` 超时，待发送队列为零。日志没有视频协商或车机请求推流。
- `session_closed sent=0` 是视频计数，旧日志没有控制包完成写出的计数。队列清空并不证明车机已解析应答。
- 车机显示 100% 不是收到视频的证据；7240 网络监听占用也不等于 USB EA 会话失败。

## 修正的程序差异

1. **限定 USB + major=2**：MATCH 后依次发送 FOREGROUND、SCREEN_ON、MD_INFO。
   版本重发不重建已经协商的编码器，未成功排队的上线消息可在重试时补发。
2. **分开两种校验方向**：STATISTIC_INFO 后的 MD_AUTHEN_RESULT 是本机接受车机；
   HU_AUTHEN_REQUEST 是车机校验手机，必须单独计算回复并处理 HU_AUTHEN_RESULT。
3. **原生 v2 视频阶段**：有效 INIT 可以继续视频协商，不强制等待 3/4 代确认消息 `0x1804c`。
   若车机发了手机校验，先等正结果；负结果或未支持的请求不会被计时器当作通过。
4. **v2 nonce**：只取 `2.0;nonce;其他段` 的第二段，按 JNI modified UTF-8 计算，设备字段与发出的 MD_INFO 一致。
5. **写出证据**：`tx ... delivery=queued` 只表示排队；`wired_tx_written` 表示 OutputStream 已接受整包。
   `wired_session_end` 分别显示 `written_messages`、`written_bytes`、`video_frames`、`pending`。
   完整写入 OutputStream 仍不是车机确认收包；要继续看 HU_INFO / STATISTIC / VIDEO_INIT / START。

## 参考与判断限制

本地对照实现：

- 反编译源码中的 `MdMain.java`：native v2 的主动上线、STATISTIC 应答和 INIT 顺序。
- 反编译源码中的 `NativePhoneVerification.java`：nonce 分段和 modified UTF-8。
- 反编译源码中的 `EanConnectManager.java`：USB 外层头为通道 BE32 + 内层总长 BE32。

USB 版本应答的规范字节仍是 `00000001 0000000a 0002 0000 00010002 0801`，本次未更改。
旧注释将重试归因于 protobuf 未知字段被严格拒绝，证据不足，已更正。
参考 Android 实现的 Honda 经验不是这台 iPhone 的实车验收。

## 已测与下一次实车观察

运行协议套件和 `scripts/run_usb_handshake_replay.sh`：同一个原生 v2 场景对基线、修改版、回滚副本分别测试。
回放使用真实生产状态机、生产 USB 队列和逐字节输入，模拟背压与三字节短写；媒体只是合成测试标记。
此测试验证握手、编码器应答和媒体分帧，不验证 iOS EA 实际传输或车辆解码。

实车只需先测试 USB：选择 USB 有线，启动本机 CarPlay，预览正常后插车机数据口。
日志应依次出现 `path=native_usb_v2`、`wired_tx_written`、车机 `98307/98343`、`98311`、`98313`，最后有视频帧写出。
若再次停住，保留本轮日志直接导出；日志会跨重启保留，测试前可用「清除」按钮建立单独起点。
