# HondaCarlifeToCarplay

![App icon](App/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png)

将 **iPhone 本机 CarPlay** 接入本田 Honda CONNECT 3.0 的 CarLife 车机，
把 CarPlay 画面、触控、方向盘媒体键和导航转向信息送到车机与仪表。
项目基于 [CarWithin](https://github.com/xmz28/CarWithin) 的本机 CarPlay
接收模块，并针对型格 / Honda CONNECT 3.0 的 CarLife 链路做了适配。

> 这是非本田官方项目。Honda、Honda 标志和相关商标归本田技研工业株式会社所有。
> 车机协议、仪表显示和不同年款/车机版本的支持范围仍需实车验证。

## 当前版本

**0.9.10 (34)** · Bundle ID：`com.xingge.carlife.probe`

- App 显示名称：`HondaCarlifeToCarplay`
- 主屏图标：Honda Fun App 官方 SVG
- 支持 USB 有线与 Wi-Fi 无线两条输出链路
- 1280×720 视频输出
- CarPlay 画面预览、触控回传
- 仪表转向卡片：下一路口方向、距离、道路名
- USB PCM 音频与蓝牙音频二选一
- USB 歌词滚动（实验）：使用汽水音乐写入系统 Now Playing 的真实 title，
  不抓取歌词服务，不伪造歌词
- 方向盘实体左右键上一首／下一首，可切换为 CarPlay 焦点移动
- URL Scheme：`xingge-carlife://start`
- App Intents / 快捷指令：开始投屏、停止投屏、打开诊断
- 启动后自动开始投屏；支持 USB 配件唤醒
- 日志自动清理 2 天前内容，也可手动清空

## 下载

- [Releases](../../releases)：提供未签名 IPA 和 SHA256。
- 未签名 IPA 需要用自己的 Apple ID / 开发证书重签后再安装；
  仓库不会上传包含个人 Team ID、设备 UDID 的描述文件。

## 使用前准备

1. iPhone 与车机完成过一次蓝牙配对，或确保车机允许 USB 连接。
2. 打开 App，按车机类型选择 **USB 有线** 或 **Wi-Fi 无线**。
3. USB 模式使用数据线连接车机；无线模式让 iPhone 与车机处于同一局域网，
   或在设置里选择车机热点。
4. 若系统弹出“连接 CarPlay 车载”，点“连接”。
5. 仪表导航需要车机支持 CarLife 的导航订阅；App 只转发 CarPlay 提供的
   转向信息，不会把整幅 CarPlay 地图投到仪表。

> 如果手机开着 Shadowrocket 等代理，代理规则可能改写本机 CarPlay 或车机
> 局域网的连接。遇到黑屏或连接超时时，先临时关闭代理，或把本机回环、
> 车机局域网加入直连规则。

## 构建

需要 Xcode 16 或更新版本、iOS 17+ SDK、Swift 5。

```sh
python3 scripts/make_xcodeproj.py
./scripts/run_tests.sh
./scripts/run_carplay_tests.sh
./scripts/package_ipa.sh
```

只构建 App：

```sh
xcodebuild \
  -project XingGeCarLife.xcodeproj \
  -scheme XingGeCarLife \
  -sdk iphoneos \
  -configuration Release \
  -derivedDataPath build/DerivedData \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
  build
```

## 签名与安装

仓库不包含任何 Apple 开发者证书、描述文件或本机配件身份私钥。
请使用自己的 Apple Development 证书和包含目标设备 UDID 的
development provisioning profile 签名。

```sh
./scripts/sign_local.sh
./scripts/install.sh
```

个人免费账号签名的 App 通常 7 天到期；付费开发者账号按描述文件有效期续签。
到期后需要重新签名安装。

## 本机 CarPlay 身份文件

`App/LocalIdentity` 只保留说明文件。真实运行所需的
`certificate.p7b`、`leaf.cer`、`private.x963` 不进入公开仓库。
请按 [CarWithin 源码构建说明](https://github.com/xmz28/CarWithin/blob/main/SOURCE-BUILD.md)
自行准备并放入该目录，然后重新执行：

```sh
python3 scripts/make_xcodeproj.py
```

缺少身份文件时，项目仍可编译，但本机 CarPlay 配件认证无法工作。

## 已知边界

- 仪表只能显示车机自己绘制的转向卡片；CarPlay 的整幅地图不会进入仪表。
- 不同 Honda CONNECT 3.0 车机版本对导航、歌词和方向盘键的实现可能不同。
- USB 歌词滚动依赖音乐 App 把当前歌词行发布为 Now Playing title；
  若车机只重绘第一屏，把“每屏字数”调小后重试。
- 无线模式受车机热点、代理、局域网隔离和 iPhone 后台策略影响；
  USB 通常更稳定。
- 本项目不是百度 CarLife 官方客户端，也不包含百度或本田的闭源代码。

## 第三方与许可

- 本仓库代码以 **AGPL-3.0-only** 发布，详见 `LICENSE`。
- CarWithin 的 iAP2、MFiSAP、Pair-Verify、原生视频接收和 HID 模块
  来自上游项目；来源哈希、修改说明和逐文件许可见 `ThirdParty/CarWithin`。
- App 图标来源：
  [Honda Fun App SVG](https://www.honda-taiwan.com.tw/images/footer/HondaFunApp.svg)。
  图标仅用于标识本项目，不代表本田官方认可。

## 相关文档

- [安装与免费签名](docs/INSTALL-FREE.md)
- [到期续签](docs/RENEW.md)
- [导航投仪表](docs/NAVIGATION-0.7.0.md)
- [导航可靠性](docs/NAVIGATION-0.7.1.md)
- [USB v2 握手](docs/USB-V2-0.8.4.md)
- [安装、续签与连接模式](docs/CONNECTION-MODES.md)
