import Combine
import SwiftUI
import UIKit

/// Projection first. All configuration and diagnostic text lives behind the settings button.
public struct ProbeView: View {
    @StateObject private var model = ProbeModel()
    @Environment(\.scenePhase) private var scenePhase
    @State private var path: [Page] = []
    @State private var confirmClear = false
    @State private var confirmWiFiDelete = false
    private enum Page: Hashable { case settings, connection, navigation, steering, diagnostics, proxy }
    public init() {}

    public var body: some View {
        NavigationStack(path: $path) {
            ProjectionHome(model: model, source: model.carPlay) {
                if model.hotspotSSID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    path = [.settings, .connection]
                } else { model.startProjection() }
            }
            .navigationTitle("HongdaCarlifeToCarplay")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { path.append(.settings) } label: {
                        Image(systemName: "gearshape.fill").frame(minWidth: 44, minHeight: 44)
                    }
                    .accessibilityLabel("设置")
                    .accessibilityIdentifier("settings.open")
                }
            }
            .navigationDestination(for: Page.self) { page in
                switch page {
                case .settings: settings
                case .connection: connectionSettings
                case .navigation: navigationSettings
                case .steering: steeringSettings
                case .diagnostics: diagnostics
                case .proxy: proxySettings
                }
            }
        }
        .onAppear {
            model.prepare()
            if let command = CarLifePendingProjectionCommand.take() {
                handleProjectionCommand(command, trigger: .intent)
            }
            #if DEBUG
            let args = ProcessInfo.processInfo.arguments
            if args.contains("--preview-settings") { path = [.settings] }
            if args.contains("--preview-connection-settings") { path = [.settings, .connection] }
            if args.contains("--preview-steering") { path = [.settings, .steering] }
            if args.contains("--preview-diagnostics") { path = [.settings, .diagnostics] }
            #endif
        }
        .onChange(of: path) { _, value in model.setSettingsVisible(!value.isEmpty) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { model.prepare() }
            else { model.backgroundedKeepingStream() }
        }
        .onOpenURL { url in
            guard let command = CarLifeProjectionURL.parse(url) else { return }
            handleProjectionCommand(command, trigger: .url)
        }
        .onReceive(NotificationCenter.default.publisher(for: ProjectionIntentNotifications.start)) { _ in
            handleProjectionCommand(.start, trigger: .intent)
        }
        .onReceive(NotificationCenter.default.publisher(for: ProjectionIntentNotifications.stop)) { _ in
            handleProjectionCommand(.stop, trigger: .intent)
        }
        .onReceive(NotificationCenter.default.publisher(for: ProjectionIntentNotifications.diagnostics)) { _ in
            handleProjectionCommand(.diagnostics, trigger: .intent)
        }
    }

    private func handleProjectionCommand(_ command: CarLifeProjectionCommand, trigger: CarLifeProjectionTrigger) {
        switch command {
        case .start: model.startProjection(trigger: trigger)
        case .stop: model.stopLocalCarPlay()
        case .diagnostics: path = [.settings, .diagnostics]
        }
    }

    private var settings: some View {
        Form {
            Section {
                NavigationLink(value: Page.connection) { Label("连接设置", systemImage: "cable.connector") }
                NavigationLink(value: Page.navigation) { Label("仪表导航", systemImage: "arrow.triangle.turn.up.right.diamond") }
                NavigationLink(value: Page.steering) { Label("方向盘与音乐", systemImage: "steeringwheel") }
            }
            Section {
                Toggle("节能模式", isOn: $model.economyMode).accessibilityIdentifier("settings.economy")
                Toggle("后台保持", isOn: $model.backgroundEnabled)
                Toggle("运行时保持亮屏", isOn: $model.keepAwake)
                Toggle("画面就绪后自动连接", isOn: $model.autoStart)
            } header: { Text("运行与能耗") } footer: {
                Text("节能模式在车机连接后暂停手机预览，车机画面继续运行。需要时可临时预览 30 秒。")
            }
            Section {
                Toggle("启动 App 自动开始投屏", isOn: $model.autoStartOnLaunch)
                    .accessibilityIdentifier("settings.autostart.launch")
                Toggle("插 USB 自动尝试投屏", isOn: $model.autoStartOnAccessory)
                    .accessibilityIdentifier("settings.autostart.accessory")
            } header: { Text("自动启动") } footer: {
                Text("自动启动使用已保存的车机 Wi-Fi。插 USB 时 iOS 是否拉起本 App 由系统配件匹配决定；用“快捷指令”个人自动化打开下面的启动链接可以保证执行。")
            }
            Section {
                Button("复制启动链接") {
                    UIPasteboard.general.string = "\(CarLifeProjectionURL.scheme)://start"
                }
                Button("复制停止链接") {
                    UIPasteboard.general.string = "\(CarLifeProjectionURL.scheme)://stop"
                }
                Text("\(CarLifeProjectionURL.scheme)://start")
                    .font(.caption.monospaced()).textSelection(.enabled)
            } header: { Text("快捷指令 / URL Scheme") } footer: {
                Text("在“快捷指令”中创建个人自动化：连接 CarPlay、连接电源或 NFC → 打开 URL。App Intent 也可在快捷指令里搜索“开始投屏”。")
            }
            Section {
                NavigationLink(value: Page.proxy) { Label("小火箭分流", systemImage: "network") }
                NavigationLink(value: Page.diagnostics) { Label("诊断与日志", systemImage: "doc.text.magnifyingglass") }
            }
            Section {
                LabeledContent("版本", value: version)
                LabeledContent("USB 画面", value: "1280 × 720")
                LabeledContent("音频方案", value: model.audioRoute.title)
            } footer: { Text("型格 · Honda CONNECT 3.0") }
        }
        .navigationTitle("设置").navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("settings.page")
    }

    private var connectionSettings: some View {
        Form {
            Section("车机连接") {
                Picker("连接方式", selection: Binding(get: { model.selectedMode }, set: model.selectMode)) {
                    ForEach(CarLifeConnectionMode.allCases, id: \.rawValue) { Text($0.title).tag($0) }
                }
                Toggle("自动寻找车机", isOn: $model.automaticDiscovery)
                if !model.automaticDiscovery {
                    TextField("车机 IPv4 地址", text: $model.targetAddress).keyboardType(.decimalPad)
                }
            }
            Section("已保存的 Wi-Fi") {
                Picker("使用配置", selection: Binding(get: { model.selectedWiFiProfileID }, set: { id in
                    if let id { model.selectWiFiProfile(id) } else { model.newWiFiProfile() }
                })) {
                    Text("新配置").tag(UUID?.none)
                    ForEach(model.wifiProfiles) { profile in
                        Text(profile.ssid).tag(Optional(profile.id))
                    }
                }.accessibilityIdentifier("settings.wifi.profiles")
                Button("新增 Wi-Fi 配置") { model.newWiFiProfile() }
            }
            Section {
                TextField("Wi-Fi 名称", text: $model.hotspotSSID)
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
                    .accessibilityIdentifier("settings.wifi.ssid")
                SecureField("Wi-Fi 密码；开放网络留空", text: $model.hotspotPassword)
                    .accessibilityIdentifier("settings.wifi.password")
                LabeledContent("兼容信道") {
                    TextField("36", text: $model.sourceChannel).keyboardType(.numberPad).multilineTextAlignment(.trailing)
                }
                Button("保存当前配置") { model.saveWiFiProfile() }
                    .accessibilityIdentifier("settings.wifi.save")
                if model.selectedWiFiProfileID != nil {
                    Button("删除当前配置", role: .destructive) { confirmWiFiDelete = true }
                }
                if !model.wifiProfileStatus.isEmpty {
                    Text(model.wifiProfileStatus).font(.subheadline)
                        .foregroundStyle(model.wifiProfileError ? Color.red : Color.secondary)
                }
                Button("打开系统设置") { model.openWiFiSettings() }
            } header: { Text("编辑配置") } footer: {
                Text("密码保存在系统钥匙串。先在系统 Wi-Fi 设置中加入所选网络，再开始投屏；切换配置不改变正在使用的连接。USB 车机地址不必填写。")
            }
            if model.isRunning {
                Section {
                    Button("重新连接车机") { model.reconnect() }
                    Button("停止车机连接", role: .destructive) { model.stop() }
                }
            }
        }
        .navigationTitle("连接设置").navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("删除当前 Wi-Fi 配置？", isPresented: $confirmWiFiDelete, titleVisibility: .visible) {
            Button("删除配置", role: .destructive) { model.deleteWiFiProfile() }
        } message: { Text("仅删除本 App 保存的配置，不影响系统已加入的网络。") }
    }

    private var navigationSettings: some View {
        Form {
            Section {
                Toggle("转发导航提示", isOn: $model.forwardNavigation)
                Toggle("导航开始时重发模块状态（实验）", isOn: $model.navigationFocusNudge)
                LabeledContent("路线数据", value: model.navigationForwarded > 0 ? "已发送给车机" : "等待导航")
                Text(model.navigationStatus).font(.subheadline).foregroundStyle(.secondary)
                if !model.navigationRefusal.isEmpty {
                    Text(model.navigationRefusal).font(.subheadline).foregroundStyle(.secondary)
                }
            } footer: {
                Text("仪表已完成静止起始提示验证，行驶中更新仍待验收。原车菜单如有“路线引导自动显示／导航自动切换”，请设为开启；仪表卡片由本田车机控制，App 只能上报导航模块状态。")
            }
            Section("当前路线") {
                Text(model.navigationDetail.isEmpty ? "启动高德等导航后显示路线信息。" : model.navigationDetail)
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("仪表导航").navigationBarTitleDisplayMode(.inline)
    }

    private var steeringSettings: some View {
        Form {
            Section {
                Toggle("仅用原厂蓝牙切歌", isOn: $model.useFactoryBluetoothKeys)
                if !model.useFactoryBluetoothKeys {
                    Picker("左右键作用", selection: $model.steeringMode) {
                        Text("上一首／下一首").tag(CarLifeLateralKeyMode.tracks)
                        Text("CarPlay 焦点").tag(CarLifeLateralKeyMode.focus)
                    }
                }
                Text(model.steeringStatus).font(.subheadline).foregroundStyle(.secondary)
            } header: { Text("方向盘") } footer: {
                Text("如果一次按键跳过两首，开启“仅用原厂蓝牙切歌”。")
            }
            Section("音乐与歌词") {
                Picker("音频方案", selection: $model.audioRoute) {
                    Text("原厂蓝牙").tag(CarLifeAudioRoute.bluetooth)
                    Text("USB PCM").tag(CarLifeAudioRoute.usbPCM)
                }.disabled(model.carPlay.isActive)
                    .accessibilityIdentifier("settings.audio.route")
                Toggle("USB 歌词滚动（实验）", isOn: $model.usbLyricScroll)
                    .disabled(model.audioRoute != .usbPCM)
                    .accessibilityIdentifier("settings.audio.lyricScroll")
                if model.usbLyricScroll && model.audioRoute == .usbPCM {
                    Picker("每屏字数", selection: $model.usbLyricWidth) {
                        ForEach([8, 10, 12, 14, 16], id: \.self) { width in
                            Text("\(width) 字").tag(width)
                        }
                    }
                    .accessibilityIdentifier("settings.audio.lyricWidth")
                }
                Text("停止投屏后选择方案。蓝牙保留汽水车载歌词；USB 将音乐、导航提示和语音混合为 48 kHz 立体声 PCM。USB 模式下 App 会把汽水当前歌词按“每屏字数”滚动发送；车机仍截断时把字数调小。")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("方向盘与音乐").navigationBarTitleDisplayMode(.inline)
    }

    private var diagnostics: some View {
        Form {
            Section {
                Toggle("详细记录", isOn: $model.detailedLogging)
                Button("刷新诊断快照") { model.setDiagnosticsVisible(true) }
                ShareLink(item: model.logFileURL) { Label("导出日志", systemImage: "square.and.arrow.up") }
                Button("手动清除日志", role: .destructive) { confirmClear = true }
                    .accessibilityIdentifier("log.clear")
            } footer: { Text("导航日志始终详细保留，无需开启详细记录。此开关只增加其他连接记录；页面不实时刷日志。") }
            Section("连接状态") {
                LabeledContent("车机", value: model.statusTitle)
                LabeledContent("视频", value: model.negotiated)
                LabeledContent("已完成写入", value: "\(model.stats.frames) 帧")
                LabeledContent("Wi-Fi 地址", value: model.localAddress.isEmpty ? "未获取" : model.localAddress)
                LabeledContent("发现状态", value: model.discovery)
            }
            Section {
                Text(model.logs.isEmpty ? "暂无记录" : model.logs.joined(separator: "\n"))
                    .font(.caption.monospaced()).textSelection(.enabled)
            } header: {
                Text("最近记录快照")
            } footer: {
                Text("日志自动保留最近 2 天，更早的记录会在启动或打开本页时清理。")
            }
        }
        .navigationTitle("诊断与日志").navigationBarTitleDisplayMode(.inline)
        .onAppear { model.setDiagnosticsVisible(true) }
        .onDisappear { model.setDiagnosticsVisible(false) }
        .confirmationDialog("清除全部日志？", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("清除日志", role: .destructive) { model.clearLogs() }
        } message: { Text("清除前可先导出保存。") }
    }

    private var proxySettings: some View {
        Form {
            Section {
                Text(model.routingStatus).font(.subheadline).foregroundStyle(.secondary)
                Button("生成直连分流片段") { model.generateRoutingFragment() }
                Button("复制分流片段") { model.copyRoutingFragment() }
                if !model.routingFragment.isEmpty {
                    Text(model.routingFragment).font(.caption.monospaced()).textSelection(.enabled)
                }
            } footer: { Text("只生成本机和车机的直连规则，不替换公司节点或完整配置。") }
        }
        .navigationTitle("小火箭分流").navigationBarTitleDisplayMode(.inline)
    }
    private var version: String {
        "\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") ?? "—")（\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") ?? "—")）"
    }
}

private struct ProjectionHome: View {
    @ObservedObject var model: ProbeModel
    @ObservedObject var source: LocalCarPlaySource
    let start: () -> Void
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(source.isActive ? (source.isReady ? model.statusTitle : "正在启动 CarPlay") : "准备好出发")
                        .font(.title.bold()).accessibilityIdentifier("projection.status")
                    Label(model.selectedMode.title + " · 1280 × 720", systemImage: model.selectedMode == .wired ? "cable.connector" : "wifi")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                ZStack {
                    Color.black
                    if source.isActive {
                        LocalCarPlayPreview(source: source)
                        if source.previewIsPaused {
                            VStack(spacing: 12) {
                                Text("手机预览已暂停").font(.headline)
                                Text("车机画面继续运行").font(.subheadline)
                                Button("预览 30 秒") { model.showTemporaryPreview() }
                                    .buttonStyle(.borderedProminent).frame(minHeight: 44)
                            }
                            .foregroundStyle(.white).padding().background(.black.opacity(0.7))
                        } else if !source.isReady { ProgressView().tint(.white).accessibilityLabel("正在连接 CarPlay") }
                    } else {
                        VStack(spacing: 12) {
                            Image(systemName: "car.side").font(.largeTitle)
                            Text("CarPlay 画面").font(.headline)
                        }.foregroundStyle(.white.opacity(0.85))
                    }
                }
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .accessibilityIdentifier("projection.preview")
                if source.isReady {
                    HStack(spacing: 16) {
                        Button { source.press(.home) } label: { Label("主页", systemImage: "house") }
                        Button { source.press(.back) } label: { Label("返回", systemImage: "chevron.backward") }
                        Spacer()
                    }.buttonStyle(.bordered).controlSize(.large)
                }
                Button {
                    if source.isActive { model.stopLocalCarPlay() } else { start() }
                } label: {
                    Label(source.isActive ? "停止投屏" : "开始投屏", systemImage: source.isActive ? "stop.fill" : "play.fill")
                        .font(.headline).frame(maxWidth: .infinity, minHeight: 48)
                }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .tint(source.isActive ? .red : .accentColor)
                .accessibilityIdentifier("projection.startStop")
                if source.isReady && !model.isRunning {
                    Button("连接车机") { model.start() }.buttonStyle(.bordered).controlSize(.large)
                }
                Text(source.isActive ? source.status : "首次使用，请在右上角设置中填写当前 Wi-Fi。插入车机 USB 后，允许本 App 与车机通信。")
                    .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let reason = model.status.reason, model.status.state == .failed {
                    Text(reason).font(.subheadline).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(24).frame(maxWidth: 600, alignment: .leading).frame(maxWidth: .infinity)
        }
        .background(Color(.systemBackground))
    }
}
