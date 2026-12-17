import Foundation
import ServiceManagement

/// Registers/unregisters the app as a macOS login item via SMAppService (macOS 13+).
/// The system is the source of truth for the current state, so the Settings toggle
/// also reflects changes the user makes in System Settings → General → Login Items.
enum LaunchAtLogin {
    private static let configuredKey = "launchAtLoginConfigured"

    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    @discardableResult
    static func setEnabled(_ enabled: Bool) -> Bool {
        do {
            if enabled {
                if SMAppService.mainApp.status != .enabled { try SMAppService.mainApp.register() }
            } else {
                if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            }
            return true
        } catch {
            Log.info("Launch at login change failed: \(error.localizedDescription)")
            return false
        }
    }

    /// Enable launch-at-login once, on the very first run. After that the user's
    /// choice (made in Settings or System Settings) is never overridden.
    static func applyDefaultOnFirstLaunch() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: configuredKey) else { return }
        defaults.set(true, forKey: configuredKey)
        setEnabled(true)
    }
}
