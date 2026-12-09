# NOTICE — 修改声明与源码提供（AGPL-3.0-only）

本文件是 **GNU Affero General Public License v3.0（AGPL-3.0-only）** 第 5 条
（修改版的显著标注）、第 6 条（分发二进制时提供 Corresponding Source）、
第 13 条（通过网络与用户交互时提供源码）所要求的声明，构成本发行版的一部分，
不得删除。

## 1. 本发行版是什么

本仓库是 **派生版本（fork / modified version）**，不是上游原版：

| 项目 | 内容 |
|---|---|
| 上游项目 | [huaungwj/HondaCarlifeToCarplay](https://github.com/huaungwj/HondaCarlifeToCarplay) v0.9.10 (34) |
| 上游许可证 | AGPL-3.0-only（见上游 `LICENSE`） |
| 二级上游 | [xmz28/CarWithin](https://github.com/xmz28/CarWithin)，快照与逐文件哈希见 `ThirdParty/CarWithin/UPSTREAM.json`，本地改动见 `ThirdParty/CarWithin/LOCAL-CHANGES.txt` |
| 本仓库 | `https://github.com/jqc-7505/HondaCarlifeToCarplay-CRV` |
| 仓库形态 | **GitHub fork**，parent 为上游 `huaungwj/HondaCarlifeToCarplay`，保留上游提交历史与来源关系 |
| 本仓库许可证 | **AGPL-3.0-only**，全文见仓库根目录 `LICENSE` |
| 首次修改日期 | **2026-12-09** |
| 修改目的 | 面向 2023 款东风本田 CR-V（Honda CONNECT 3.0 / 有线 CarLife）做适配性检查与功能完善，并提供可复现的云端编译与测试 |

本仓库以**公开仓库**方式发布，任何获得本程序（含未签名 IPA）的人都可以从上述地址
获取完整 Corresponding Source，包括本 `NOTICE.md`、`LICENSE`、全部源码、构建脚本、
`.github/workflows/` 中的编译工作流，以及生成该 IPA 的确切提交。每个 CI 产物都附带
`SOURCE-INFO.txt`，记录构建所用的 commit SHA、上游地址、许可证与工作流路径。

## 2. 依据 AGPL-3.0 第 5(a) 条的修改标注

以下文件相对上游 v0.9.10 被**新增或改动**（2026-12-09）。所有新增源码文件均带
`SPDX-License-Identifier: AGPL-3.0-only` 头。

### 2.1 车型与画面档位（功能完善）

| 文件 | 类型 | 说明 |
|---|---|---|
| `Sources/CarLifeKit/VehicleProfile.swift` | 新增 | 车型档位（型格 2023/24、CR-V 2023+、CONNECT 3.0 通用）、视频档位（720p30/60、1080p30/60）、USB EA 协议优先级偏好、UserDefaults 持久化与非法值回退 |
| `Sources/CarLifeKit/ConnectionMode.swift` | 改动 | `prioritised` / `matching` 增加 `preference:` 重载；默认行为保持 `.documentedFirst` 不变；诊断文案去掉车型硬编码 |
| `Sources/CarLifeKit/DrivingPolicy.swift` | 改动 | 新增 `applyVideoTier(to:defaults:)`，把画面档位同步到协商上限与帧率 |
| `Sources/LocalCarPlay/LocalCarPlaySource.swift` | 改动 | 本机 CarPlay 源的尺寸/帧率、触控反向映射改用同一档位；启动日志带档位名 |
| `Sources/CarLifeProbeUI/WiredLink.swift` | 改动 | `EASession` 协议尝试顺序按车型档位排序；`wired_started` 记录车型、协议偏好、画面档位 |
| `Sources/CarLifeProbeUI/ProbeModel.swift` | 改动 | 新增 3 个持久化设置并在启动时恢复；两处 `CarLifeConfig` 创建时应用档位；日志与连接参数动态化 |
| `Sources/CarLifeProbeUI/ProbeView.swift` | 改动 | 新增「设置 → 车型与画面」页（车型 / 画面 / USB 协议顺序）；去掉写死的 `1280 × 720` 与「型格」footer；新增 `--preview-vehicle` 调试参数 |
| `Tests/CarLifeKitTests/VehicleProfileTests.swift` | 新增 | 6 组 host 测试：默认值不变、CR-V 实验档位、协议排序不新增协议、档位合法性、持久化与损坏值回退 |
| `Tests/CarLifeKitTests/main.swift` | 改动 | 注册 `VehicleProfileTests.run()` |
| `Tests/CarLifeKitTests/DiscoveryPlanTests.swift` | 改动 | 同步更新一条依赖旧诊断文案的断言 |
| `XingGeCarLife.xcodeproj/project.pbxproj` | 改动 | 由 `scripts/make_xcodeproj.py` 重新生成，纳入上述新增 Swift 文件 |
| `docs/CR-V-2023-适配检查.md` | 新增 | CR-V 适配性检查报告、证据、功能完善清单、首次上车 9 步排查、验证范围记录 |

### 2.2 云端构建与测试（本次新增，2026-12-09）

| 文件 | 类型 | 说明 |
|---|---|---|
| `.github/workflows/build-test-ipa.yml` | 新增 | macOS 编译工作流：Python 单测 → Swift host 协议测试 → Swift LocalCarPlay 测试（不依赖 MFi 身份的子集）→ 生成 Xcode 工程 → `xcodebuild` 未签名编译 → 打 IPA → 上传产物 + 溯源信息 |
| `scripts/run_tests.sh` | 改动 | 目标架构由写死 `arm64` 改为 `CARLIFE_HOST_ARCH` 或 `uname -m`，使 host 测试可在任意 macOS runner 上原生运行；默认行为不变 |
| `scripts/run_carplay_tests.sh` | 改动 | 同上，`-arch` 与 3 处 `-target` 改为本机架构变量 |
| `scripts/make_xcodeproj.py` | 改动 | 把 `NOTICE.md` 与 `LICENSE` 一并加入 App 资源，使每个二进制都随附许可与修改声明（AGPL §6） |
| `NOTICE.md` | 新增 | 本文件 |
| `README.md` | 改动 | 增加派生版本声明、CI 编译说明、源码公开与许可入口 |

工作流只使用上游已有的公开构建脚本（`make_xcodeproj.py` / `run_tests.sh` /
`run_carplay_tests.sh` / `package_ipa.sh` 的等价 `xcodebuild` 命令），未引入任何
专有 SDK、私有证书、设备 UDID 或 MFi 身份材料。

## 3. 依据 AGPL-3.0 第 6 / 13 条的源码提供

- **Corresponding Source**：本公开仓库的全部内容（含 `LICENSE`、`NOTICE.md`、
  `Sources/`、`App/`、`Tests/`、`scripts/`、`ThirdParty/`、`.github/workflows/`）。
- **精确版本**：每个 IPA 产物随附 `SOURCE-INFO.txt`，其中记录构建的 `git` commit SHA；
  用 `git checkout <sha>` 即可复现该二进制。
- **构建方式**：`.github/workflows/build-test-ipa.yml`，或本地
  `python3 scripts/make_xcodeproj.py && ./scripts/run_tests.sh && ./scripts/package_ipa.sh`。
- **网络交互**：本 App 通过 CarPlay / CarLife 与用户设备交互。若你以托管服务形式向
  用户提供本程序功能，请按 AGPL-3.0 第 13 条向所有用户提供上述 Corresponding Source，
  并保持本 `NOTICE.md` 中的源码入口有效。
- **二进制分发**：分发未签名或已签名 IPA 时，必须同时提供本文件、完整 `LICENSE`
  与上述源码入口。IPA 内也包含 `LICENSE` 资源文件（由 `make_xcodeproj.py` 加入）。

## 4. 第三方组件与许可

- `ThirdParty/CarWithin/LICENSE`、`LICENSES`、`THIRD_PARTY_NOTICES.txt`、
  `BigInt-LICENSE.md`：上游 CarWithin 及其 BigInt (MIT) 等组件的原始许可声明，
  全部保留且可在本仓库查阅。
- `ThirdParty/CarWithin/UPSTREAM.json`：上游文件名与 SHA-256 对照，便于核验来源。
- `ThirdParty/CarWithin/LOCAL-CHANGES.txt`：上游代码在本项目中的整合与改动说明。
- 组合后的应用源码整体以 **AGPL-3.0-only** 提供；原有逐文件 GPL / MIT 声明保持有效。

## 5. 不随本发行版提供的内容与免责

- **Apple MFi / iAP2 配件身份**：`App/LocalIdentity/` 只含说明文件，不包含
  `certificate.p7b`、`leaf.cer`、`private.x963` 或任何证书私钥。缺少身份时程序可编译，
  但本机 CarPlay 配件认证不会工作。身份必须由使用者依法自行取得。
- **Apple 开发者签名材料**：仓库不含证书、描述文件、Team ID、设备 UDID；
  CI 产出的 IPA 为**未签名**，需使用者自行签名安装。
- **商标**：Honda、Honda 标志及相关商标归本田技研工业株式会社所有。本项目非本田、
  百度或 Apple 官方项目，与其无隶属、认可或认证关系。
- **不提供担保**：按 AGPL-3.0 第 15 / 16 条，本程序按「现状」提供，不提供任何明示或
  默示担保。CR-V 2023 的实车可用性**未经本仓库验证**，详见
  `docs/CR-V-2023-适配检查.md`。
