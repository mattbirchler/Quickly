import Foundation

/// System Settings panes as launcher results: "bluetooth", "displays".
public enum SettingsPanes {
    /// The name people know each pane by, its extension's bundle id, and
    /// other words that should find it. The Info.plist names are no use
    /// ("PowerPreferences", "WiFiSettings"), so the names live here.
    static let known: [(title: String, id: String, keywords: [String])] = [
        ("Wi-Fi", "com.apple.wifi-settings-extension", ["wifi", "wireless", "internet"]),
        ("Bluetooth", "com.apple.BluetoothSettings", []),
        ("Network", "com.apple.Network-Settings.extension", ["ethernet", "dns", "firewall"]),
        ("VPN", "com.apple.NetworkExtensionSettingsUI.NESettingsUIExtension", []),
        ("Battery", "com.apple.Battery-Settings.extension", ["power", "energy", "low power"]),
        ("General", "com.apple.systempreferences.GeneralSettings", []),
        ("About", "com.apple.SystemProfiler.AboutExtension", ["about this mac", "serial number"]),
        ("Software Update", "com.apple.Software-Update-Settings.extension", ["update macos"]),
        ("Storage", "com.apple.settings.Storage", ["disk space"]),
        ("AirDrop & Handoff", "com.apple.AirDrop-Handoff-Settings.extension", ["airplay", "continuity"]),
        ("Login Items & Extensions", "com.apple.LoginItems-Settings.extension", ["startup items", "background items"]),
        ("Language & Region", "com.apple.Localization-Settings.extension", ["locale"]),
        ("Date & Time", "com.apple.Date-Time-Settings.extension", ["clock", "time zone"]),
        ("Sharing", "com.apple.Sharing-Settings.extension", ["screen sharing", "file sharing", "remote login"]),
        ("Time Machine", "com.apple.Time-Machine-Settings.extension", ["backup"]),
        ("Transfer or Reset", "com.apple.Transfer-Reset-Settings.extension", ["erase"]),
        ("Startup Disk", "com.apple.Startup-Disk-Settings.extension", []),
        ("Accessibility", "com.apple.Accessibility-Settings.extension", ["voiceover", "zoom", "reduce motion"]),
        ("Appearance", "com.apple.Appearance-Settings.extension", ["dark mode", "light mode", "accent color"]),
        ("Apple Intelligence & Siri", "com.apple.Siri-Settings.extension", ["siri"]),
        ("Control Center", "com.apple.ControlCenter-Settings.extension", ["menu bar"]),
        ("Desktop & Dock", "com.apple.Desktop-Settings.extension", ["stage manager", "hot corners", "mission control", "widgets"]),
        ("Displays", "com.apple.Displays-Settings.extension", ["monitor", "resolution", "night shift", "brightness"]),
        ("Spotlight", "com.apple.Spotlight-Settings.extension", ["search"]),
        ("Wallpaper", "com.apple.Wallpaper-Settings.extension", ["desktop picture", "screen saver"]),
        ("Notifications", "com.apple.Notifications-Settings.extension", ["alerts", "banners"]),
        ("Sound", "com.apple.Sound-Settings.extension", ["volume", "audio", "output", "input", "microphone"]),
        ("Focus", "com.apple.Focus-Settings.extension", ["do not disturb", "dnd"]),
        ("Screen Time", "com.apple.Screen-Time-Settings.extension", []),
        ("Lock Screen", "com.apple.Lock-Screen-Settings.extension", ["screen saver", "sleep display"]),
        ("Privacy & Security", "com.apple.settings.PrivacySecurity.extension", ["permissions", "full disk access", "filevault", "automation", "screen recording"]),
        ("Touch ID & Password", "com.apple.Touch-ID-Settings.extension", ["fingerprint", "login password"]),
        ("Users & Groups", "com.apple.Users-Groups-Settings.extension", ["accounts"]),
        ("Internet Accounts", "com.apple.Internet-Accounts-Settings.extension", ["mail accounts"]),
        ("Game Center", "com.apple.Game-Center-Settings.extension", []),
        ("Game Controllers", "com.apple.Game-Controller-Settings.extension", ["gamepad"]),
        ("Apple Account", "com.apple.systempreferences.AppleIDSettings", ["apple id", "icloud"]),
        ("Family", "com.apple.Family-Settings.extension", ["family sharing"]),
        ("Wallet & Apple Pay", "com.apple.WalletSettingsExtension", ["cards"]),
        ("Keyboard", "com.apple.Keyboard-Settings.extension", ["shortcuts", "dictation", "text replacement", "input sources"]),
        ("Mouse", "com.apple.Mouse-Settings.extension", ["scroll", "tracking speed"]),
        ("Trackpad", "com.apple.Trackpad-Settings.extension", ["gestures", "tap to click"]),
        ("Printers & Scanners", "com.apple.Print-Scan-Settings.extension", ["printing"]),
    ]

    static let extensionsFolder = URL(fileURLWithPath: "/System/Library/ExtensionKit/Extensions")

    /// The panes this version of macOS has. Each pane is an extension in the
    /// system folder; its file also supplies the icon.
    public static func scan() -> [SearchItem] {
        var paths: [String: String] = [:]
        let files = (try? FileManager.default.contentsOfDirectory(at: extensionsFolder, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.pathExtension == "appex" {
            guard let data = try? Data(contentsOf: file.appendingPathComponent("Contents/Info.plist")),
                  let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  let id = plist["CFBundleIdentifier"] as? String else { continue }
            paths[id] = file.path
        }
        return known.compactMap { pane in
            // If the folder can't be read at all, offer every pane anyway.
            guard files.isEmpty || paths[pane.id] != nil,
                  let url = URL(string: "x-apple.systempreferences:" + pane.id) else { return nil }
            return SearchItem(id: "settings:" + pane.id, kind: .settingsPane, title: pane.title, url: url,
                              iconPath: paths[pane.id], aliases: pane.keywords)
        }
    }
}
