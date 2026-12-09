import Foundation

/// Driving defaults are shared by the real model and the host regression tests.
enum CarLifeDrivingPolicy {
    static let width = 1280
    static let height = 720
    static let backgroundMigrationKey = "background.driving.v093"

    static func backgroundEnabled(in defaults: UserDefaults) -> Bool {
        // 0.9.2 persisted the old default false. Migrate it once rather than preserving the
        // known lock/background failure forever; later explicit choices remain respected.
        if !defaults.bool(forKey: backgroundMigrationKey) {
            defaults.set(true, forKey: "backgroundEnabled")
            defaults.set(true, forKey: backgroundMigrationKey)
        }
        return defaults.bool(forKey: "backgroundEnabled")
    }

    /// Applies the saved video tier to a fresh CarLifeConfig. The upstream
    /// defaults (1920x1140 ceiling, 30 fps) are only kept when no tier was saved;
    /// the receiver source still uses the same tier so scaling and touch mapping
    /// agree with the negotiated picture.
    static func applyVideoTier(to config: inout CarLifeConfig,
                               defaults: UserDefaults = .standard) {
        let tier = CarLifeVehicleProfileStore.videoTier(defaults)
        guard tier.isValid else { return }
        config.maxWidth = tier.width
        config.maxHeight = tier.height
        config.fps = tier.fps
    }
}
