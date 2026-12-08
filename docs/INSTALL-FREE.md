# 用免费 Apple ID 装到 iPhone

免费账号（Personal Team）能装，只是有三条硬限制，先看清再动手：

| 限制 | 数值 | 影响 |
| --- | --- | --- |
| 描述文件有效期 | **7 天** | 到期 App 打不开，重跑一次签名脚本即可，数据不丢 |
| 同时安装的自签 App | **3 个** | 装第四个要先删一个 |
| 每 7 天可注册的 App ID | **10 个** | 反复改 Bundle ID 会把这个额度用光 |
| 可选能力（entitlement） | **没有** | 没有热点自动加入、没有 multicast、没有推送 |

这个 App 已经按「没有可选能力」编译：entitlements 是空的，发现走单播不靠 multicast，
加入车机热点失败时会提示你到「设置 → 无线局域网」手动连。所以免费账号能完整跑起来。

---

## 路径 0：用本机已有的证书（最快，不用登录）

如果你本机的登录钥匙串里已经有 Apple Development 证书，并且有包含这台 iPhone 的
development 描述文件，就完全不需要重新登录 Apple ID。证书名、Team ID 和到期日
以 `./scripts/sign_local.sh --check` 的输出为准：

```bash
./scripts/sign_local.sh --check   # 打印识别到的设备 / 描述文件 / 证书
./scripts/sign_local.sh           # 签名并安装到连着的 iPhone
./scripts/sign_local.sh --ipa     # 只留 build/XingGeCarLife-0.2.0-signed.ipa
```

脚本会自动从 USB 序列号推出设备 UDID，挑出「未过期 + 包含这台设备 + 通配 App ID」
的描述文件，再在钥匙串里找配对的那张证书。

## 路径 A：Xcode 直连（最稳，推荐）

前提：Mac 上装了 Xcode，iPhone 用数据线连着，手机上点过「信任」。

1. **登录账号**
   Xcode → Settings…（⌘,）→ Accounts → 左下角 `+` → Apple ID → 登录你的免费账号。
2. **生成证书**
   选中列表里的 **Personal Team** → 右下 **Manage Certificates…** → 左下角 `+` → **Apple Development**。
   看到一条 `Apple Development: 你的名字 (XXXXXXXXXX)` 就成了。
3. **跑脚本**
   ```bash
   cd /path/to/XingGeCarLife
   ./scripts/sign_free.command
   ```
   脚本会问你 Team ID（Xcode → Accounts 里 Personal Team 后面括号里的 10 位），
   然后自动 `-allowProvisioningUpdates` 申请描述文件、编译、`devicectl` 安装。
4. **手机上信任**
   设置 → 通用 → VPN 与设备管理 → 开发者 App → 选你的 Apple ID → 信任。

想只留一个签名好的 IPA、不直接装：

```bash
./scripts/sign_free.command --ipa
# build/XingGeCarLife-0.2.0-free-signed.ipa
```

只想看缺什么、不改任何东西：

```bash
./scripts/sign_free.command --check
```

---

## 路径 B：Sideloadly（不打开 Xcode 也能签）

1. 装 [Sideloadly](https://sideloadly.io)（macOS 版）。
2. iPhone 连 Mac，解锁，点「信任」。
3. 把 `build/XingGeCarLife-0.2.0-unsigned.ipa` 拖进 Sideloadly 的 IPA 框。
4. `Apple account` 填你的免费 Apple ID，点 Start。
5. 弹出 2FA 时填手机上收到的 6 位验证码。
6. 装完去 设置 → 通用 → VPN 与设备管理 → 信任。

Sideloadly 用的也是免费开发者证书，同样是 **7 天**。

---

## 路径 C：爱思助手（Windows / Mac 都行）

1. 装爱思助手，iPhone 连上并信任。
2. 工具箱 → **IPA 签名** → 添加 IPA → 选 `build/XingGeCarLife-0.2.0-unsigned.ipa`。
3. 勾「使用 Apple ID 签名」，填免费账号和密码，开始签名。
4. 签完在「已签名 IPA」里点安装。
5. 设置 → 通用 → VPN 与设备管理 → 信任。

---

## 卡住了看这里

### `Unable to process request - PLA Update available`

Apple 开发者协议更新了，**Xcode 里点不掉**，只能网页同意一次：

1. 浏览器打开 <https://developer.apple.com/account>
2. 用同一个 Apple ID 登录，页面顶部会出现协议横幅，勾选同意。
3. 回 Xcode，重新 Manage Certificates → `+` → Apple Development。

### 网页登录要手机验证码，但号码停机了

不用旧号码也能改：在一台**已经登录这个 Apple ID 的 iPhone/iPad** 上

设置 → 顶部你的名字 → 登录与安全 → 双重认证 → **受信任电话号码** → 编辑 → 添加新号码

新号码会收到验证短信，之后网页登录的 2FA 就走新号码。
（这一步要输设备锁屏密码，不需要旧号码。）

### `This device is associated with another Apple Account`

一台设备 90 天内只能换绑一次 Apple ID 的购买关联。等，或者换一台手机。

### App 装上了但连不上车机

1. 第一次点「启动发送」时，iOS 会弹「允许查找并连接本地网络设备」——**必须允许**。
   拒了就去 设置 → 型格CarLife → 本地网络 打开。
2. 确认「网络」卡片显示 **已连 Wi-Fi**，并且 `en0` 有 192.168.x.x 地址。
3. 车机热点频段选 **2.4G**，SSID 用纯英文数字。
4. 还不行就在「车机 IP」里手填车机地址（车机热点下通常是 `192.168.43.1` 或 `192.168.1.1`）。

### 7 天后打不开

正常。重跑 `./scripts/sign_free.command` 覆盖安装，App 里的设置和日志会保留。

---

## 到期与续签

描述文件到期后 App 会打不开，数据不丢。续期只需要一条命令，详见 **[RENEW.md](RENEW.md)**。

```bash
./scripts/check_expiry.sh    # 看还剩多少天
./scripts/sign_local.sh      # 续好描述文件后重签并安装
```

## 装好之后，车里怎么用

1. 车机：设置 → 网络设置 → Wi-Fi 热点 → 打开（频段 2.4G）
2. iPhone：设置 → 无线局域网 → 连这个热点
3. 车机：打开百度 CarLife，停在「等待手机连接」
4. App：点「启动发送」
5. 车机问手机类型：选 **安卓**

连上后车机屏幕会出现彩条 + 网格 + 一条扫过去的高亮竖条。
用手指点车机屏幕，**十字和扩散圆环会画在你点的位置**——这就是触控回传通了。
App 首页的「触控延迟」是车机触摸到达 → 下一帧交给 socket 的间隔，可以直接和君用盒子对比。
