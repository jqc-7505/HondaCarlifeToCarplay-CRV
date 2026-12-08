# 到期了怎么办

## 先看清上限

iOS 上「装一次永久用」只有一条路：**App Store 上架**。除此之外所有签名都有期限：

| 方式 | 有效期 | 到期后 | 装的时候要连电脑吗 |
| --- | --- | --- | --- |
| 免费 Apple ID | **7 天** | App 打不开 | 要 |
| 付费账号 开发 / Ad Hoc 描述文件 | **1 年** | App 打不开 | 开发要，Ad Hoc 不用 |
| TestFlight | **每个 build 90 天** | 那个 build 打不开 | 不用，手机上自动更新 |
| App Store | 永久 | — | 不用 |

**1 年是侧载的天花板**，付费企业账号（$299/年）也是 1 年，而且要求 100 人以上企业资质。
所以「永远不签」在侧载这条路里不存在；能做的是把续期成本压到一条命令。

## 你这个包现在的时间

```
$ ./scripts/check_expiry.sh
profile : iOS Team Provisioning Profile: *
team    : <YOUR_TEAM_ID>
devices : 1
expires : <PROFILE_EXPIRY>
left    : <DAYS_LEFT>
status  : 正常
```

## 到期那天会发生什么

- 图标还在，点开闪一下退出去，或者提示「无法验证 App」
- **App 里的数据不会丢**：日志、设置都在沙盒里，重签覆盖安装后还在
- 车机那边不用做任何事

## 续期为什么便宜

描述文件是一张「许可证」，证书是一把「钥匙」。**私钥存在你 Mac 的登录钥匙串里，不会随描述文件过期而消失**。续期换的是那张纸，不是那把钥匙：

1. 重新生成描述文件（Xcode 勾一次 Automatically manage signing，或开发者门户里 Edit → Save）
2. 跑一次 `codesign -f` 把新纸塞进包里

所以续期 = **一条命令**：

```bash
./scripts/package_ipa.sh                 # 如果 build/signed 里的 .app 还在，这步可以跳过
cp -R /tmp/xingge-ipa/Build/Products/Release-iphoneos/XingGeCarLife.app build/signed/
./scripts/sign_local.sh                  # 自动挑最新描述文件 + 配对证书，重签并安装
./scripts/check_expiry.sh                # 确认新的到期日
```

`sign_local.sh` 每次都重新扫描述文件目录，永远挑「未过期 + 含这台设备 + 通配 App ID」里最新的那一份，所以不需要改任何配置。

## 证书也过期了怎么办

证书和描述文件一般同一天到期。证书过期时：

1. Xcode → Settings → Accounts → 选中 team → **Manage Certificates…** → `+` → Apple Development
2. 会生成一把新钥匙和一张新证书；Xcode 同时会拉一份新的通配描述文件
3. 回来跑 `./scripts/sign_local.sh`，脚本会自动用新证书（它按描述文件里的证书指纹匹配，不写死名字）

想保留同一把私钥（这样历史上所有描述文件继续有效），就去开发者门户
Certificates → `+` → Apple Development → 上传本机生成的 CSR（钥匙串访问 → 证书助理 → 从证书颁发机构请求证书 → 存储到磁盘）。

## 换手机

描述文件里绑的是设备 UDID。换手机后：

1. 新手机连 Mac，点「信任」
2. 开发者门户 Devices → `+` → 填新 UDID（或 Xcode 自动注册）
3. 描述文件 Edit → 勾上新设备 → Save
4. `./scripts/sign_local.sh`

`sign_local.sh` 会自己从 USB 序列号读出新的 UDID，不用手填。

## 想彻底不用管

| 方案 | 实际成本 | 适合你吗 |
| --- | --- | --- |
| **一年一签（当前）** | 每年 1 次，1 条命令 | ✅ 最省事 |
| **Ad Hoc 分发** | 同样一年一续，但装的时候不用连电脑，ipa 拖进爱思即可 | 想在车里/另一台电脑上装时有用 |
| **TestFlight 内部测试** | 每 90 天要传一个新 build | ❌ 比一年一签更频繁 |
| **App Store 上架** | 永久，但要过审；这个探针用了自建协议栈，不适合上架 | ❌ |
| **企业证书 / MDM** | 1 年，需企业资质（D-U-N-S + 100 人） | ❌ |

结论：**保持现在这套「一年一条命令」是最优解**，其余方案要么更频繁，要么拿不到资质。

## 可选：到期前自动提醒

想的话可以挂一个每周检查的 LaunchAgent，剩 30 天时在通知中心弹一条。核心就一句：

```bash
./scripts/check_expiry.sh | grep -q "30 天内到期" && osascript -e 'display notification "型格CarLife 该续签了" with title "签名到期"'
```

需要的话告诉我，我把它装成 `~/Library/LaunchAgents` 里的定时任务。
