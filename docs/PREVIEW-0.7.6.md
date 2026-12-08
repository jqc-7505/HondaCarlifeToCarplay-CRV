# 0.7.6（15）：锁屏返回预览衔接

本次只优化手机预览，不修改 0.7.5 已恢复的首次配件握手、CarLife 输出或音频路由。

## 与参考实现的差异

参考 CarWithin 的 `resumeLocalVideo()` 把实际的 `skippedLocalVideo` 传给显示层；
本工程以前每次 `prepare()` 都传 `skippedFrames: true`，包括没有后台间隔的前台事件。
此外，后台立即 flush、前台再 flush 后才等待关键帧，会扩大解码器重建期间的空隙。

## 本次修改

- `PreviewFrameGate.setEnabled()` 幂等，并返回是否真正从禁用切为启用。只有实际暂停过
  手机预览才报告跳帧；重复前台回调不重置尚在处理的票据或背压。
- `H264Surface` 在 `willResignActive`、解码资源仍可用时，经公开
  `AVSampleBufferVideoRenderer.displayedPixelBuffer()` 保留最后一张已显示帧。
  缓存只在内存保存一帧，不加第二个预览解码器，不持续截图。
- 后台不提前 flush；回来后先等待 IDR，拿到新关键帧才重置并入队。
- 新帧真正显示后才撤下保留帧。不能只检查 `isReadyForDisplay`，因为它可能仍描述旧帧：
  本版比较新旧显示缓冲的身份，且持有旧缓冲以防池复用造成误判。
- 过渡不加淡入淡出或隐式动画。保留帧和实时帧颜色一致性纳入截图取样检查。
- 保留帧不是实时交互画面，暂时禁用预览触摸；恢复实时画面后再启用。停止时立即释放缓存。
- 日志新增 `preview_hold`、`preview_decoder_reset idr_ready=1`、
  `preview_resume_live fresh_displayed=1 held_ms=... resume_ms=...`。
  没有新视频时保留最后一帧并请求关键帧，不用固定计时器假装已恢复实时画面。

## 验证方式

`scripts/run_preview_continuity_test.sh` 在 iPhone 模拟器里直接编译生产的
`H264Surface.swift`，使用 VideoToolbox 编码的真实 IDR / P / IDR 测试帧和真实 UIKit
显示层；记录 flush 调用并检查保留帧、新帧及主动停止。另测只进入 inactive、没有后台
跳帧的返回流程。测试图片是绿/橙色夹具，不是真实 CarPlay 桌面。

同一夹具分别运行旧版、修复版和独立回滚副本。旧版重现新 IDR 前提前重置；修复版需
满足提前重置为 0、收到 IDR 后仅重置 1 次、确认新显示缓冲后撤下保留帧。

这不等于模拟了真实 iOS 锁屏的所有资源回收行为。安装后仍需在 iPhone 上实际锁屏、
解锁确认观感；长时间后台导致的整个 CarPlay 会话中断与短暂预览黑闪分别验收。

复测：

```sh
./scripts/run_tests.sh
./scripts/run_carplay_tests.sh
./scripts/run_local_receiver_integration.sh
./scripts/run_preview_continuity_test.sh
./scripts/run_transport_integration.sh
./scripts/run_video_bridge_test.sh
```

完整输入、字面结果、退出码、签名安装及独立回滚记录见 `artifacts/v0.7.6/VERIFICATION.txt`。
