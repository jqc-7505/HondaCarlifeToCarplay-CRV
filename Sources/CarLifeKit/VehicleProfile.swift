// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// Which declared EA protocol string the probe tries first.
///
/// A head unit may report several protocol strings at once. `documentedFirst`
/// preserves the upstream order (the Microchip-documented CarLife vehicle
/// protocol first, Honda-specific strings second). `hondaFirst` is intended for
/// Honda CONNECT 3.0 head units whose wired CarLife channel is announced under
/// a Honda-specific string. This is only an ordering preference: the app still
/// opens sessions exclusively for strings that are BOTH declared in
/// `Info.plist` AND reported by the accessory. A prompt naming Baidu is never
/// evidence that this app was authorised.
public enum CarLifeUSBProtocolPreference: String, CaseIterable, Equatable {
    case documentedFirst
    case hondaFirst

    public var title: String {
        self == .hondaFirst ? "本田专用优先" : "标准 CarLife 优先"
    }

    public var note: String {
        self == .hondaFirst
            ? "先尝试 com.honda.* 系列协议，适合车机把 CarLife 暴露在本田专用协议下的情况；若插线后一直提示「协议尚未匹配」，切回标准优先。"
            : "上游默认顺序：com.baidu.CarLifeVehicleProtocol 优先，其余按声明顺序。"
    }
}

/// Video output tiers.
///
/// The upstream 0.9.10 build hard-codes 1280x720 @ 30 fps in the receiver
/// configuration, the driving policy, the preview label and the reverse touch
/// geometry. A head unit that negotiates a different picture still needs the
/// correct SOURCE size for aspect-fit scaling and touch mapping, so the source
/// size and the ceiling must be changed together.
public enum CarLifeVideoTier: String, CaseIterable, Equatable {
    case hd720p30
    case hd720p60
    case fullHD1080p30
    case fullHD1080p60

    public var width: Int { self == .hd720p30 || self == .hd720p60 ? 1280 : 1920 }
    public var height: Int { self == .hd720p30 || self == .hd720p60 ? 720 : 1080 }

    public var fps: Int {
        switch self {
        case .hd720p30, .fullHD1080p30: return 30
        case .hd720p60, .fullHD1080p60: return 60
        }
    }

    public var title: String { "\(width) × \(height) · \(fps) fps" }

    /// `CarLifeConfig.validate()` allows 16...1920 / 16...1140 / 1...60 fps;
    /// `ReceiverConfiguration.validate()` allows 320...3840 / 320...2160 /
    /// 30...60 fps; `CarPlayInfo.sanitizedFPS` quantises to 5 fps steps.
    /// Every tier satisfies all three, so switching tiers cannot produce an
    /// invalid configuration.
    public var isValid: Bool {
        width % 2 == 0 && height % 2 == 0 && (320...1920).contains(width)
            && (320...1140).contains(height) && (30...60).contains(fps) && fps % 5 == 0
    }
}

/// Head-unit presets.
///
/// The upstream project was developed against a 2023/2024 GAC Honda Integra
/// (Honda CONNECT 3.0 / Display Audio 3). A 2023 Dongfeng Honda CR-V uses the
/// same generation of Honda CONNECT 3.0, a 10.1-inch screen and a wired Baidu
/// CarLife channel, but its Display Audio firmware, EA protocol string and
/// negotiated picture are NOT confirmed by any real-car log in this repository.
/// Presets make those differences explicit and configurable instead of being
/// hard-coded strings in the UI.
///
/// `integra2023` is the default and keeps the shipped behaviour unchanged.
public enum CarLifeVehicleProfile: String, CaseIterable, Equatable {
    case integra2023
    case crv2023
    case hondaConnect3Generic

    public var displayName: String {
        switch self {
        case .integra2023: return "型格 2023 / 2024（上游验证车）"
        case .crv2023: return "CR-V 2023+（东风本田）"
        case .hondaConnect3Generic: return "Honda CONNECT 3.0 通用"
        }
    }

    public var headUnit: String {
        switch self {
        case .integra2023: return "广汽本田 型格 · Honda CONNECT 3.0"
        case .crv2023: return "东风本田 CR-V · Honda CONNECT 3.0 · 10.1 英寸"
        case .hondaConnect3Generic: return "Honda CONNECT 3.0（未指定车型）"
        }
    }

    public var usbProtocolPreference: CarLifeUSBProtocolPreference {
        switch self {
        case .integra2023: return .documentedFirst
        case .crv2023, .hondaConnect3Generic: return .hondaFirst
        }
    }

    /// Shown verbatim in the UI. Never claim real-car behaviour that was not logged.
    public var verificationNote: String {
        switch self {
        case .integra2023:
            return "上游在此车型上采集过实车日志，但 USB v2 握手尚未通过：0.8.4 实车日志显示车机每约 3 秒重发 98305 后握手超时，0.8.5 的修正版文档明确标注「实车是否接受本握手」未验证。见 docs/USB-V2-0.8.4.md、USB-V2-0.8.5.md。"
        case .crv2023:
            return "同为 Honda CONNECT 3.0 + 有线 CarLife，架构与协议栈匹配；但本仓库没有任何 CR-V 实车日志。EA 协议串、车机协商分辨率、码率上限与仪表导航都需实车确认。首次上车请导出诊断日志。"
        case .hondaConnect3Generic:
            return "仅按平台代际推断，未做任何实车验证。用于排查时临时切换，不建议作为长期档位。"
        }
    }

    public var isExperimental: Bool { self != .integra2023 }
}

/// Persistence for the vehicle preset. All reads fall back to the shipped
/// defaults, so an unknown or corrupted value can never break a drive.
public enum CarLifeVehicleProfileStore {
    public static let profileKey = "vehicle.profile"
    public static let videoTierKey = "vehicle.videoTier"
    public static let protocolPreferenceKey = "vehicle.usbProtocolPreference"

    public static let defaultProfile: CarLifeVehicleProfile = .integra2023
    public static let defaultVideoTier: CarLifeVideoTier = .hd720p30

    public static func profile(_ defaults: UserDefaults = .standard) -> CarLifeVehicleProfile {
        guard let raw = defaults.string(forKey: profileKey),
              let value = CarLifeVehicleProfile(rawValue: raw) else { return defaultProfile }
        return value
    }

    public static func videoTier(_ defaults: UserDefaults = .standard) -> CarLifeVideoTier {
        guard let raw = defaults.string(forKey: videoTierKey),
              let value = CarLifeVideoTier(rawValue: raw), value.isValid else { return defaultVideoTier }
        return value
    }

    /// An explicit override wins; otherwise the preset's own preference applies.
    public static func usbProtocolPreference(_ defaults: UserDefaults = .standard) -> CarLifeUSBProtocolPreference {
        if let raw = defaults.string(forKey: protocolPreferenceKey),
           let value = CarLifeUSBProtocolPreference(rawValue: raw) { return value }
        return profile(defaults).usbProtocolPreference
    }

    public static func setProfile(_ value: CarLifeVehicleProfile, _ defaults: UserDefaults = .standard) {
        defaults.set(value.rawValue, forKey: profileKey)
        // A preset switch clears a manual override so the preset's own ordering applies.
        defaults.removeObject(forKey: protocolPreferenceKey)
    }

    public static func setVideoTier(_ value: CarLifeVideoTier, _ defaults: UserDefaults = .standard) {
        guard value.isValid else { return }
        defaults.set(value.rawValue, forKey: videoTierKey)
    }

    public static func setUSBProtocolPreference(_ value: CarLifeUSBProtocolPreference?,
                                                _ defaults: UserDefaults = .standard) {
        guard let value else { defaults.removeObject(forKey: protocolPreferenceKey); return }
        defaults.set(value.rawValue, forKey: protocolPreferenceKey)
    }
}
