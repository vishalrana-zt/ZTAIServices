import Foundation

/// Remembers that the app closed in the middle of on-device recognition, so a crash there can't repeat on
/// every recording. The pause is temporary: on-device voice is tried again after an app update or a few
/// days, instead of leaving the person on slower cloud voice for good.
struct OnDeviceVoiceQuarantine {
    static let retryAfter: TimeInterval = 3 * 24 * 60 * 60

    private static let armedKey = "SpeechToTextManager.appleAdvancedArmed"
    private static let activeKey = "SpeechToTextManager.appleAdvancedQuarantined"
    private static let versionKey = "SpeechToTextManager.appleAdvancedQuarantinedVersion"
    private static let dateKey = "SpeechToTextManager.appleAdvancedQuarantinedAt"

    let defaults: UserDefaults
    let appVersion: String

    init(defaults: UserDefaults = .standard, appVersion: String = Self.currentAppVersion) {
        self.defaults = defaults
        self.appVersion = appVersion
    }

    static var currentAppVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? ""
        let build = info?["CFBundleVersion"] as? String ?? ""
        return "\(version)-\(build)"
    }

    var isActive: Bool { defaults.bool(forKey: Self.activeKey) }

    func arm() { defaults.set(true, forKey: Self.armedKey) }
    func disarm() { defaults.set(false, forKey: Self.armedKey) }

    func clear() {
        [Self.armedKey, Self.activeKey, Self.versionKey, Self.dateKey].forEach(defaults.removeObject)
    }

    /// Call once at launch, before any recording.
    func resolveAtLaunch(now: Date = Date()) {
        if defaults.bool(forKey: Self.armedKey) {
            defaults.set(false, forKey: Self.armedKey)
            defaults.set(true, forKey: Self.activeKey)
            defaults.set(appVersion, forKey: Self.versionKey)
            defaults.set(now.timeIntervalSince1970, forKey: Self.dateKey)
            return
        }
        guard isActive else { return }
        // No version or date means an older app set it, back when it never ended.
        let age = now.timeIntervalSince1970 - defaults.double(forKey: Self.dateKey)
        let isSameVersion = defaults.string(forKey: Self.versionKey) == appVersion
        if !isSameVersion || age < 0 || age >= Self.retryAfter { clear() }
    }
}
