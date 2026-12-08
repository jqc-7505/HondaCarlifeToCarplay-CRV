# 型格 CarLife 0.5.0（6）桌边验收

## 这一版改变了什么

旧版是 CarLife 测试彩条探针。这一版接入 CarWithin 的本机 CarPlay
配件握手、原生加密视频接收和 HID 触控模块。它不绘制假的 CarPlay 桌面。
CarLife 输出保留 USB 有线 / Wi-Fi 无线二选一，画面按车机协商尺寸缩放，
触控按相同黑边几何映射回 1280×720 的 CarPlay 画面。

本机 CarPlay 和车机输出是两个阶段。看到手机上的真实桌面之后，才连接车机。
本机阶段仍需 iPhone 加入 Wi-Fi，即使最后选择 USB 传输 CarLife。

## 现在，在桌边做

1. iPhone 连接桌边 Wi-Fi，打开“型格CarLife”。
2. 在“先测试本机 CarPlay”填写当前 Wi-Fi 名称、密码，兼容信道先保留 36。
   这些信息填在手机里，无需发给其他人。开放网络密码留空。
3. 点“启动本机 CarPlay”。系统弹“连接 CarPlay 车载”时点“连接”；
   本地网络权限提示也要允许。
4. 观察真实 CarPlay 桌面，点主页、返回，并在预览里点一个图标。
   只有收到真实视频并且原生显示层就绪，连接车机按钮才启用。
5. 如果未出现真实桌面，分享右上角完整日志，先不去车旁。

## 桌边通过后，到车旁做

先停止本机 CarPlay，iPhone 在系统设置中加入车机热点，更新 App 中的
热点名称和密码，重新启动本机 CarPlay 并确认预览。

- USB：选“USB 有线” → “连接车机”，接车机支持 CarLife 的数据口。
  如果出现属于本 App 的配件通信授权，点允许。若弹窗写“百度 CarLife+”，
  那不是本 App 的授权。当前 Honda 配件协议匹配与 USB 传输尚需实车验证。
- Wi-Fi：选“Wi-Fi 无线” → “连接车机”，车机打开 CarLife；若询问手机类型，
  选安卓。能开热点不等于必然支持无线 CarLife，仍需车机实际回连。
- 模式切换会先关旧的 CarLife 链路；不会为换模式重复启动本机 CarPlay。
- 声音使用手机/车机蓝牙；这一版没有实现 CarLife 音频输出或静音后台保活。
  测试时保持 App 前台、手机亮屏。

## 通过标准

A. 桌边：系统接受本机配件、RTSP 验证完成、收到真实视频、显示层就绪、
   用户看到真实 CarPlay 桌面且触控生效。
B. 车旁：所选链路握手完成、车机显示真实画面、回传触控能操作 CarPlay。
C. 停止、拔插、重连、切换模式都不留下旧链路。

构建成功、安装成功、本机硬件转码测试通过，都不等于 A 或 B 已完成。

## 源码与构建

集成源： https://github.com/xmz28/CarWithin
本机配件入口使用其 DirectAccessoryTransport / SameDeviceProbe；
协议与第三方许可在 ThirdParty/CarWithin，完整对应源码在 Sources/LocalCarPlay。
本地身份资源按该项目公开构建说明，来自已核对 SHA-256 的 v1.0.10 发布包。
它们不属于代码许可证，源码归档不包含这些资源或 Apple 签名材料。

```sh
./scripts/run_tests.sh
./scripts/run_carplay_tests.sh
./scripts/run_transport_integration.sh
./scripts/run_video_bridge_test.sh
python3 scripts/make_xcodeproj.py
./scripts/package_ipa.sh
```

模拟器只用于界面与编译；本机 CarPlay 配件入口要求真实 iPhone。
验证细节和回滚见 artifacts/v0.5.0/VERIFICATION.txt。
