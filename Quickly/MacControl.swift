import AppKit
import CoreAudio
import CoreWLAN
import IOKit.pwr_mgt
import QuicklyKit

/// Carries out the built-in commands. Anything that talks to another
/// process runs off the main thread, and only failures and results that
/// can't be seen get a notification.
final class MacControl {
    static let shared = MacControl()

    /// Set while Quickly is holding this Mac awake. No end date: until it's turned off.
    private(set) var awake: (id: IOPMAssertionID, until: Date?)?
    private var awakeTimer: Timer?

    func perform(_ command: MacCommand) {
        if case .window(let move) = command { return moveWindow(move) }
        Usage.record(.macCommand, item: command.usageName)
        switch command {
        case .lock: lock()
        case .sleep: run("/usr/bin/pmset", ["sleepnow"], failure: "Couldn’t put this Mac to sleep")
        case .emptyTrash: emptyTrash()
        case .volume(let level): script("set volume output volume \(level) without output muted")
        case .volumeUp: script("set volume output volume ((output volume of (get volume settings)) + 10) without output muted")
        case .volumeDown: script("set volume output volume ((output volume of (get volume settings)) - 10)")
        case .mute: script("set volume with output muted")
        case .unmute: script("set volume without output muted")
        case .darkMode: appearance("true")
        case .lightMode: appearance("false")
        case .toggleAppearance: appearance("not dark mode")
        case .wifi(let on): wifi(on)
        case .keepAwake(let minutes): keepAwake(minutes)
        case .allowSleep: allowSleep()
        case .screenshot(let shot): screenshot(shot)
        case .window: break
        // The "show dialog" events: macOS asks, counts down, and lets apps object to unsaved work.
        case .restart: script("tell application \"loginwindow\" to «event aevtrrst»", app: "loginwindow")
        case .shutDown: script("tell application \"loginwindow\" to «event aevtrsdn»", app: "loginwindow")
        case .logOut: script("tell application \"loginwindow\" to «event aevtlogo»", app: "loginwindow")
        case .sleepDisplay: run("/usr/bin/pmset", ["displaysleepnow"], failure: "Couldn’t turn the display off")
        case .screenSaver:
            NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Library/CoreServices/ScreenSaverEngine.app"))
        case .showDesktop: showDesktop()
        case .hideOthers: hideOthers()
        case .ejectAll: ejectAll()
        case .quitAll: quitAll()
        case .switchWindows: (NSApp.delegate as? AppDelegate)?.follow(.windows(""), counted: false)
        case .showHiddenFiles: hiddenFiles(true)
        case .hideHiddenFiles: hiddenFiles(false)
        case .toggleHiddenFiles: hiddenFiles(nil)
        case .muteMic: microphone(muted: true)
        case .unmuteMic: microphone(muted: false)
        case .toggleMic: microphone(muted: nil)
        case .playPause: mediaKey(16)
        case .nextTrack: mediaKey(17)
        case .previousTrack: mediaKey(18)
        case .forceQuitApp(let name):
            guard let app = NSWorkspace.shared.runningApplications.first(where: { $0.activationPolicy == .regular && $0.localizedName == name }),
                  app.forceTerminate() else { return say("Couldn’t force quit \(name)", symbol: "exclamationmark.triangle") }
        case .quitApp(let name):
            guard let app = NSWorkspace.shared.runningApplications.first(where: { $0.activationPolicy == .regular && $0.localizedName == name }),
                  app.terminate() else { return say("Couldn’t quit \(name)", symbol: "exclamationmark.triangle") }
        }
    }

    private func say(_ title: String, _ message: String? = nil, symbol: String? = nil, action: Toast.Action? = nil) {
        ToastCenter.shared.show(Toast(symbol: symbol, title: title, message: message, duration: action == nil ? 4 : 8, action: action))
    }

    // MARK: Other processes

    nonisolated private struct Outcome: Sendable {
        let succeeded: Bool
        let output: String
        let error: String
    }

    nonisolated private static func launch(_ path: String, _ arguments: [String]) async -> Outcome {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                let output = Pipe(), error = Pipe()
                process.executableURL = URL(fileURLWithPath: path)
                process.arguments = arguments
                process.standardOutput = output
                process.standardError = error
                do { try process.run() } catch {
                    return continuation.resume(returning: Outcome(succeeded: false, output: "", error: error.localizedDescription))
                }
                // These print a line at most, so reading one after the other can't fill a pipe.
                let printed = output.fileHandleForReading.readDataToEndOfFile()
                let complaint = error.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                continuation.resume(returning: Outcome(succeeded: process.terminationStatus == 0,
                                                       output: String(decoding: printed, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines),
                                                       error: String(decoding: complaint, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)))
            }
        }
    }

    private func run(_ path: String, _ arguments: [String], failure: String) {
        Task {
            let outcome = await Self.launch(path, arguments)
            if !outcome.succeeded { say(failure, outcome.error.isEmpty ? nil : outcome.error, symbol: "exclamationmark.triangle") }
        }
    }

    private func script(_ source: String, app: String? = nil, then: ((String) -> Void)? = nil) {
        Task {
            let outcome = await Self.launch("/usr/bin/osascript", ["-e", source])
            if outcome.succeeded { then?(outcome.output); return }
            // -1743: macOS hasn't been told Quickly may control that app.
            if let app, outcome.error.contains("-1743") {
                say("Allow Quickly to control \(app)", "Turn it on under Automation, then try again.", symbol: "hand.raised",
                    action: .init(label: "Open Settings") { Self.openPrivacy("Automation") })
            } else {
                say("That didn’t work", outcome.error, symbol: "exclamationmark.triangle")
            }
        }
    }

    static func openPrivacy(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_" + pane) { NSWorkspace.shared.open(url) }
    }

    // MARK: Commands

    private func lock() {
        // What the Apple menu's Lock Screen does. There's no public call for it.
        typealias Lock = @convention(c) () -> Int32
        if let library = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_NOW),
           let symbol = dlsym(library, "SACLockScreenImmediate") {
            _ = unsafeBitCast(symbol, to: Lock.self)()
        } else {
            say("Couldn’t lock the screen", "Press ⌃⌘Q to lock it yourself.", symbol: "exclamationmark.triangle")
        }
    }

    private func emptyTrash() {
        script("tell application \"Finder\" to count items of trash", app: "Finder") { [weak self] text in
            guard let self else { return }
            let count = Int(text) ?? 0
            guard count > 0 else { return say("The Trash is already empty", symbol: "trash") }
            let alert = NSAlert()
            alert.messageText = count == 1 ? "Delete the item in the Trash?" : "Delete all \(count) items in the Trash?"
            alert.informativeText = "You can’t undo this."
            alert.addButton(withTitle: "Empty Trash").hasDestructiveAction = true
            alert.addButton(withTitle: "Cancel")
            NSApp.activate(ignoringOtherApps: true)
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            script("tell application \"Finder\" to empty trash", app: "Finder") { [weak self] _ in self?.say("Trash emptied", symbol: "trash") }
        }
    }

    private func appearance(_ dark: String) {
        script("tell application \"System Events\" to tell appearance preferences to set dark mode to \(dark)", app: "System Events")
    }

    private func wifi(_ on: Bool) {
        do {
            guard let interface = CWWiFiClient.shared().interface() else { return say("This Mac has no Wi-Fi", symbol: "wifi.slash") }
            try interface.setPower(on)
            say(on ? "Wi-Fi is on" : "Wi-Fi is off", symbol: on ? "wifi" : "wifi.slash")
        } catch {
            say("Couldn’t change Wi-Fi", error.localizedDescription, symbol: "exclamationmark.triangle")
        }
    }

    /// Finder only reads the setting when it starts, so it's restarted. Its
    /// windows come back where they were.
    private func hiddenFiles(_ wanted: Bool?) {
        Task {
            let showing = await Self.launch("/usr/bin/defaults", ["read", "com.apple.finder", "AppleShowAllFiles"]).output
            let show = wanted ?? !["1", "true", "yes"].contains(showing.lowercased())
            let written = await Self.launch("/usr/bin/defaults", ["write", "com.apple.finder", "AppleShowAllFiles", "-bool", show ? "true" : "false"])
            guard written.succeeded else { return say("Couldn’t change hidden files", written.error, symbol: "exclamationmark.triangle") }
            _ = await Self.launch("/usr/bin/killall", ["Finder"])
            say(show ? "Hidden files are showing" : "Hidden files are hidden", symbol: show ? "eye" : "eye.slash")
        }
    }

    private func microphone(muted wanted: Bool?) {
        guard let muted = Microphone.isMuted, Microphone.set(muted: wanted ?? !muted) else {
            // Some microphones, a lot of USB ones, have no switch or level a Mac can reach.
            return say("This microphone can’t be muted from here", "Use the switch on the microphone.", symbol: "mic.slash")
        }
        let mute = wanted ?? !muted
        say(mute ? "Microphone muted" : "Microphone is on", symbol: mute ? "mic.slash.fill" : "mic.fill")
    }

    private func showDesktop() {
        // Mission Control's own switch for it. It returns right away.
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/System/Applications/Mission Control.app/Contents/MacOS/Mission Control")
        process.arguments = ["1"]
        do { try process.run() } catch { say("Couldn’t show the desktop", symbol: "exclamationmark.triangle") }
    }

    private func quitAll() {
        let apps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && $0.processIdentifier != getpid() && $0.bundleIdentifier != "com.apple.finder"
        }
        guard !apps.isEmpty else { return say("Nothing else is open", symbol: "xmark.rectangle.stack") }
        // The same request ⌘Q sends, so an app with unsaved work still asks.
        let asked = apps.filter { $0.terminate() }.count
        say(asked == 1 ? "Asked 1 app to quit" : "Asked \(asked) apps to quit", symbol: "xmark.rectangle.stack")
    }

    private func hideOthers() {
        let front = NSWorkspace.shared.frontmostApplication
        for app in NSWorkspace.shared.runningApplications
        where app.activationPolicy == .regular && app != front && app.processIdentifier != getpid() && !app.isHidden {
            app.hide()
        }
    }

    private func ejectAll() {
        let keys: Set<URLResourceKey> = [.volumeIsEjectableKey, .volumeIsRemovableKey, .volumeIsInternalKey, .volumeNameKey]
        let disks = (FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: Array(keys), options: [.skipHiddenVolumes]) ?? []).filter {
            guard let values = try? $0.resourceValues(forKeys: keys) else { return false }
            return values.volumeIsEjectable == true || values.volumeIsRemovable == true || values.volumeIsInternal == false
        }.filter { $0.path != "/" }
        guard !disks.isEmpty else { return say("There’s nothing to eject", symbol: "eject") }
        Task {
            let failed = await Task.detached { () -> [String] in
                disks.compactMap { disk in
                    do { try NSWorkspace.shared.unmountAndEjectDevice(at: disk); return nil } catch { return disk.lastPathComponent }
                }
            }.value
            if failed.isEmpty {
                say(disks.count == 1 ? "Ejected \(disks[0].lastPathComponent)" : "Ejected \(disks.count) disks", symbol: "eject.fill")
            } else {
                say("Couldn’t eject " + failed.joined(separator: ", "), "Something may still be using it.", symbol: "exclamationmark.triangle")
            }
        }
    }

    /// Presses a media key, the way the keyboard's own keys do. 16 is play, 17 next, 18 previous.
    private func mediaKey(_ key: Int) {
        guard AXIsProcessTrusted() else {
            return say("Allow Quickly to press media keys", "Turn it on under Accessibility, then try again.", symbol: "hand.raised",
                       action: .init(label: "Open Settings", handler: Paster.openAccessibilitySettings))
        }
        for down in [true, false] {
            let flags = NSEvent.ModifierFlags(rawValue: down ? 0xA00 : 0xB00)
            let data = (key << 16) | ((down ? 0xA : 0xB) << 8)
            NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                               subtype: 8, data1: data, data2: -1)?.cgEvent?.post(tap: .cghidEventTap)
        }
    }

    private func moveWindow(_ move: WindowMove) {
        do {
            try WindowMover.perform(move)
            Usage.record(.windowMoved)
        } catch .notAllowed {
            say(WindowMover.Problem.notAllowed.text, "Turn it on under Accessibility, then try again.", symbol: "hand.raised",
                action: .init(label: "Open Settings", handler: Paster.openAccessibilitySettings))
        } catch {
            say(error.text, symbol: "macwindow")
        }
    }

    // MARK: Staying awake

    private func keepAwake(_ minutes: Int?) {
        release()
        var id = IOPMAssertionID(0)
        // Keeps the display on too. macOS drops it when Quickly quits.
        guard IOPMAssertionCreateWithName(kIOPMAssertPreventUserIdleDisplaySleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                          "Quickly: Keep Mac Awake" as CFString, &id) == kIOReturnSuccess else {
            return say("Couldn’t keep this Mac awake", symbol: "exclamationmark.triangle")
        }
        let until = minutes.map { Date().addingTimeInterval(Double($0) * 60) }
        awake = (id, until)
        if let until {
            let timer = Timer(fire: until, interval: 0, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.release()
                    self?.say("This Mac can sleep again", symbol: "cup.and.saucer")
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            awakeTimer = timer
        }
        say("Keeping this Mac awake", until.map { "Until " + $0.formatted(date: .omitted, time: .shortened) } ?? "Open Quickly to stop.",
            symbol: "cup.and.saucer.fill")
    }

    private func allowSleep() {
        guard awake != nil else { return say("Quickly isn’t keeping this Mac awake", symbol: "cup.and.saucer") }
        release()
        say("This Mac can sleep again", symbol: "cup.and.saucer")
    }

    private func release() {
        if let awake { IOPMAssertionRelease(awake.id) }
        awake = nil
        awakeTimer?.invalidate()
        awakeTimer = nil
    }

    /// Shown on Home while it's on, so there's always a way to stop it.
    var awakeRow: LauncherRow? {
        guard let awake else { return nil }
        let detail = awake.until.map { "Until " + $0.formatted(date: .omitted, time: .shortened) + ", ↩ stops" } ?? "↩ stops"
        return LauncherRow(icon: .symbol(MacCommand.keepAwake(minutes: nil).symbol), title: "Keeping this Mac awake", detail: detail, action: .mac(.allowSleep))
    }

    // MARK: Screenshots

    /// Where ⇧⌘3 saves them.
    private static var screenshotFolder: URL {
        let chosen = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location").map { ($0 as NSString).expandingTildeInPath }
        var isFolder: ObjCBool = false
        if let chosen, FileManager.default.fileExists(atPath: chosen, isDirectory: &isFolder), isFolder.boolValue { return URL(fileURLWithPath: chosen) }
        return FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
    }

    private func screenshot(_ shot: MacCommand.Shot) {
        guard CGPreflightScreenCaptureAccess() else {
            CGRequestScreenCaptureAccess()
            return say("Allow Quickly to take screenshots", "Turn it on under Screen Recording, then try again.", symbol: "hand.raised",
                       action: .init(label: "Open Settings") { Self.openPrivacy("ScreenCapture") })
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let file = Self.screenshotFolder.appendingPathComponent("Screenshot \(formatter.string(from: Date())).png")
        let mode = switch shot {
        case .screen: ["-m"]
        case .window: ["-i", "-W"]
        case .selection: ["-i", "-s"]
        }
        Task {
            // Long enough for the launcher to be off the screen.
            try? await Task.sleep(for: .milliseconds(250))
            let outcome = await Self.launch("/usr/sbin/screencapture", mode + [file.path])
            // Pressing Escape leaves no file and isn't a failure.
            guard FileManager.default.fileExists(atPath: file.path) else {
                if !outcome.error.isEmpty { say("Couldn’t take a screenshot", outcome.error, symbol: "exclamationmark.triangle") }
                return
            }
            say("Screenshot saved", file.deletingLastPathComponent().lastPathComponent, symbol: "camera.viewfinder",
                action: .init(label: "Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file]) })
        }
    }
}

/// The microphone macOS is using now. Muting is the device's own mute
/// switch when it has one and its input level at zero when it doesn't, so
/// every app hears silence.
private enum Microphone {
    /// The level to go back to when a microphone with no mute switch is unmuted.
    private static let levelKey = "microphoneLevelBeforeMute"

    private static var device: AudioDeviceID? {
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr,
              device != kAudioObjectUnknown else { return nil }
        return device
    }

    /// The whole device when it has one control, or each channel when it doesn't.
    private static func controls(_ selector: AudioObjectPropertySelector, on device: AudioDeviceID) -> [AudioObjectPropertyAddress] {
        func settable(_ element: UInt32) -> AudioObjectPropertyAddress? {
            var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioDevicePropertyScopeInput, mElement: element)
            var canSet: DarwinBoolean = false
            guard AudioObjectHasProperty(device, &address), AudioObjectIsPropertySettable(device, &address, &canSet) == noErr, canSet.boolValue else { return nil }
            return address
        }
        if let main = settable(kAudioObjectPropertyElementMain) { return [main] }
        return (1...8).compactMap { settable(UInt32($0)) }
    }

    private static func read<Value>(_ address: AudioObjectPropertyAddress, on device: AudioDeviceID, into value: Value) -> Value? {
        var address = address, value = value
        var size = UInt32(MemoryLayout<Value>.size)
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    private static func write<Value>(_ value: Value, to address: AudioObjectPropertyAddress, on device: AudioDeviceID) -> Bool {
        var address = address, value = value
        return AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<Value>.size), &value) == noErr
    }

    /// Nil when this microphone has nothing to mute it with.
    static var isMuted: Bool? {
        guard let device else { return nil }
        if let mute = controls(kAudioDevicePropertyMute, on: device).first { return read(mute, on: device, into: UInt32(0)).map { $0 != 0 } }
        if let level = controls(kAudioDevicePropertyVolumeScalar, on: device).first { return read(level, on: device, into: Float32(0)).map { $0 == 0 } }
        return nil
    }

    static func set(muted: Bool) -> Bool {
        guard let device else { return false }
        let mutes = controls(kAudioDevicePropertyMute, on: device)
        if !mutes.isEmpty { return mutes.allSatisfy { write(UInt32(muted ? 1 : 0), to: $0, on: device) } }
        let levels = controls(kAudioDevicePropertyVolumeScalar, on: device)
        guard let first = levels.first else { return false }
        let current = read(first, on: device, into: Float32(0)) ?? 0
        if muted, current > 0 { UserDefaults.standard.set(current, forKey: levelKey) }
        let saved = UserDefaults.standard.float(forKey: levelKey)
        let target: Float32 = muted ? 0 : (current > 0 ? current : (saved > 0 ? saved : 0.75))
        return levels.allSatisfy { write(target, to: $0, on: device) }
    }
}
