import AppKit
import QuicklyKit
import Security
import Sparkle

/// Quickly's updates, through Sparkle.
///
/// Only the notarized release, signed with Developer ID, updates itself. A
/// local build (`make install`, `make run`) is signed with Apple
/// Development, and letting Sparkle replace it with the release swaps the
/// signing identity under macOS's privacy settings, which silently drops
/// the Accessibility permission that pasting and window moves depend on.
final class Updates {
    static let shared = Updates()

    static let isOn: Bool = isSignedWithDeveloperID()

    /// "0.1 (3)"
    static var version: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }

    /// Starts the daily check when this copy is allowed to update.
    private let controller = SPUStandardUpdaterController(startingUpdater: Updates.isOn, updaterDelegate: nil, userDriverDelegate: nil)

    var automatic: Bool {
        get { controller.updater.automaticallyChecksForUpdates }
        set { controller.updater.automaticallyChecksForUpdates = newValue }
    }

    func check() {
        guard Self.isOn else {
            ToastCenter.shared.show(Toast(symbol: "hammer", title: "This is a local build", message: "It doesn’t update itself. Run make install for the latest."))
            return
        }
        Usage.record(.updateCheck)
        // Quickly has no Dock icon, so Sparkle's window would open behind
        // whatever app is in front.
        NSApp.activate(ignoringOtherApps: true)
        controller.updater.checkForUpdates()
    }

    /// Checks this process's own signature against Apple's Developer ID
    /// Application certificate (OID 1.2.840.113635.100.6.1.13).
    private static func isSignedWithDeveloperID() -> Bool {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return false }
        var requirement: SecRequirement?
        let text = "anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13]" as CFString
        guard SecRequirementCreateWithString(text, [], &requirement) == errSecSuccess, let requirement else { return false }
        return SecCodeCheckValidity(code, [], requirement) == errSecSuccess
    }
}
