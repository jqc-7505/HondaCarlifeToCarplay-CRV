# 0.8.5（22）USB 版本重发应答 + 外层头整包写出

依据用户提供的 0.8.4 实车日志（未提交，路径与哈希已隐去）。
0.8.4 已能写出 65538/65563/65560/65540/65574，但车机仍每约 3 秒重发 98305，
始终不发 98307/98343/98311/98313，最终 `handshake_timeout phase=device_sent pending=20`。

## 缺陷一：版本重发被去重抑制

0.8.4 收到重复的 98305 时只记 `version_resend_ignored`，**不再回 65538**。

参考手机端没有这个抑制：

- `CarlifeCmdProtocol.java:43-54` 对每个 `MSG_CMD_HU_PROTOCOL_VERSION` 都重新构造
  `CarlifeProtocolVersionMatchStatus` 并发送，没有 `already sent` 标记。
- `ConnectServiceProxy.java:60-68` 明确让 `0x10002` 绕过 `isProtocolVersionMatch` 门禁。
- `CarlifeActivity.java:434-436` 只有 `matchStatus == 1` 才置位该门禁。

车机重发 98305 正说明它还没看到一次可解析的 65538。改法：每次 98305 都回 65538（`08 01`）。

**只重复 65538**。参考手机端的 65563/65560 来自 98343、65540 来自 98307，
从不随版本重发；重建身份字节会让待确认的手机校验失效。因此
`sendNativeStartupIfNeeded()` 仍由自身一次性标志保护，只在被拒写时重试。

## 缺陷二：外层 8 字节头可能被拆成多次传输

`CarLifeOutputQueue.drain` 原来按**字节预算**切分，一次 `drain` 可能把 8 字节外层头
写成 3 字节 + 5 字节两次传输。

车机侧对短读是致命的：

- `AOAHostSetup.java:352-356`：`dataLen != len` 直接抛异常。
- `AOAConnectManager.java:266-290`：先 `bulkTransferIn(msgHead, 8)` 读外层头，
  失败即 `break` 读线程，**没有重连**。
- `aoa.c:631-657`：参考实现把外层头作为独立 bulk transfer，body 另发。

改法：按**块**写出，`maxChunks` 取代字节预算。`CarLifeFraming.usbChunks` 的第 0 块
本来就是 8 字节外层头，其余是 body，所以整块写出即复现两次传输约定。

## 验证

| 检查 | 结果 | 退出码 |
|---|---|---|
| `CHECK.sh BASELINE`（0.8.4） | `PASSED: 1212`；`VERSION_RETRY_REPLIED=0`；`RESULT: BASELINE RETRY SUPPRESSED` | 0 |
| `CHECK.sh MODIFIED`（0.8.5） | `PASSED: 1231`；`VERSION_RETRY_REPLIED=1`；`RESULT: USB V2 RETRY REPLAY PASSED` | 0 |
| `CHECK.sh ROLLBACK` | `ROLLBACK: RESTORED 179 ORIGINAL FILE HASHES`；`VERSION_RETRY_REPLIED=0` | 0 |
| `scripts/run_tests.sh` | `PASSED: 1231` | 0 |
| `scripts/run_carplay_tests.sh` | `LOCAL_CARPLAY_TESTS: 89 executed, 0 failures` | 0 |
| `scripts/run_transport_integration.sh` | TCP + UDP 全部 PASS | 0 |
| `scripts/package_ipa.sh` | `** BUILD SUCCEEDED **` | 0 |
| `codesign --verify --strict` | `valid on disk` / `satisfies its Designated Requirement` | 0 |
| `devicectl device install app` | `bundleID: com.xingge.carlife.probe` | 0 |
| `devicectl device info apps` | `型格CarLife 0.8.5 22` | 0 |

回放里的媒体是合成测试标记，不代表真实 H.264 解码结果。

## 未验证

- 实车 Honda CONNECT 3.0 是否接受本握手。
- iOS EA 是否真正把控制包送达车机（`wired_tx_written` 只代表 OutputStream 接受整包）。
- 仪表导航转发、蓝牙歌词、方向盘切歌仍待实车验收。

## 实车步骤

1. 打开 App → 点「清除」日志 → 选 USB 有线。
2. 启动本机 CarPlay，确认预览正常。
3. 插车机数据口。

期望日志：`version_resend_replied count=N`（每次 98305 都有）→ 车机 `98307` 或 `98343`
→ `98311` → `98313` → 视频帧写出。若仍卡住，导出新日志按首个失败阶段定位。
