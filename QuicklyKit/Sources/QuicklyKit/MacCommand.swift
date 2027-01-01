import Foundation

/// Things Quickly can do to this Mac on its own, with no skill and no
/// Claude. A command only claims words that say exactly what it does.
/// "Sleep in 20 minutes" says more than `sleep` can do, so it's left for a
/// skill.
public enum MacCommand: Hashable, Sendable {
    public enum Shot: String, CaseIterable, Sendable { case screen, window, selection }

    case lock, sleep, emptyTrash
    case volume(Int), volumeUp, volumeDown, mute, unmute
    case darkMode, lightMode, toggleAppearance
    case wifi(Bool)
    /// Nil minutes: until it's turned off.
    case keepAwake(minutes: Int?)
    case allowSleep
    case screenshot(Shot)
    /// The name of a running app.
    case quitApp(String)
    /// Moves the front window.
    case window(WindowMove)
    /// macOS asks before it does any of these three.
    case restart, shutDown, logOut
    case sleepDisplay, screenSaver, showDesktop, hideOthers, ejectAll
    case playPause, nextTrack, previousTrack
    /// Asks every open app but Finder to quit, the way ⌘Q does.
    case quitAll
    /// Opens the list of every app's open windows.
    case switchWindows
    /// The name of a running app.
    case forceQuitApp(String)
    /// Finder's dot files and the Library folder.
    case showHiddenFiles, hideHiddenFiles, toggleHiddenFiles
    /// The input level, not the speakers.
    case muteMic, unmuteMic, toggleMic

    /// The ones with nothing to fill in, in the order they're offered.
    public static let fixed: [MacCommand] = [
        .lock, .sleep, .emptyTrash, .volumeUp, .volumeDown, .mute, .unmute, .darkMode, .lightMode, .toggleAppearance,
        .wifi(true), .wifi(false), .keepAwake(minutes: nil), .allowSleep,
        .screenshot(.screen), .screenshot(.window), .screenshot(.selection),
        .restart, .shutDown, .logOut, .sleepDisplay, .screenSaver, .showDesktop, .hideOthers, .ejectAll,
        .playPause, .nextTrack, .previousTrack, .quitAll, .switchWindows,
        .muteMic, .unmuteMic, .toggleMic, .showHiddenFiles, .hideHiddenFiles, .toggleHiddenFiles,
    ] + WindowMove.allCases.map(MacCommand.window)

    public var title: String {
        switch self {
        case .lock: "Lock Screen"
        case .sleep: "Sleep"
        case .emptyTrash: "Empty Trash"
        case .volume(let level): "Set Volume to \(level)%"
        case .volumeUp: "Volume Up"
        case .volumeDown: "Volume Down"
        case .mute: "Mute"
        case .unmute: "Unmute"
        case .darkMode: "Dark Mode"
        case .lightMode: "Light Mode"
        case .toggleAppearance: "Switch Light or Dark Mode"
        case .wifi(let on): on ? "Turn Wi-Fi On" : "Turn Wi-Fi Off"
        case .keepAwake(nil): "Keep Mac Awake"
        case .keepAwake(let minutes?): "Keep Mac Awake for " + DurationParser.words(for: minutes * 60)
        case .allowSleep: "Let Mac Sleep Again"
        case .screenshot(.screen): "Screenshot the Screen"
        case .screenshot(.window): "Screenshot a Window"
        case .screenshot(.selection): "Screenshot a Selection"
        case .quitApp(let name): "Quit \(name)"
        case .window(let move): move.title
        case .restart: "Restart Mac"
        case .shutDown: "Shut Down Mac"
        case .logOut: "Log Out"
        case .sleepDisplay: "Turn Display Off"
        case .screenSaver: "Start Screen Saver"
        case .showDesktop: "Show Desktop"
        case .hideOthers: "Hide Other Apps"
        case .ejectAll: "Eject All Disks"
        case .playPause: "Play or Pause"
        case .nextTrack: "Next Track"
        case .previousTrack: "Previous Track"
        case .quitAll: "Quit All Apps"
        case .switchWindows: "Switch Windows"
        case .forceQuitApp(let name): "Force Quit \(name)"
        case .showHiddenFiles: "Show Hidden Files"
        case .hideHiddenFiles: "Hide Hidden Files"
        case .toggleHiddenFiles: "Show or Hide Hidden Files"
        case .muteMic: "Mute Microphone"
        case .unmuteMic: "Unmute Microphone"
        case .toggleMic: "Mute or Unmute Microphone"
        }
    }

    public var symbol: String {
        switch self {
        case .lock: "lock.fill"
        case .sleep: "moon.zzz.fill"
        case .emptyTrash: "trash"
        case .volume, .volumeUp: "speaker.wave.3.fill"
        case .volumeDown, .unmute: "speaker.wave.1.fill"
        case .mute: "speaker.slash.fill"
        case .darkMode: "moon.fill"
        case .lightMode: "sun.max.fill"
        case .toggleAppearance: "circle.lefthalf.filled"
        case .wifi(let on): on ? "wifi" : "wifi.slash"
        case .keepAwake: "cup.and.saucer.fill"
        case .allowSleep: "cup.and.saucer"
        case .screenshot(.screen): "camera.viewfinder"
        case .screenshot(.window): "macwindow"
        case .screenshot(.selection): "rectangle.dashed"
        case .quitApp: "power"
        case .window(let move): move.symbol
        case .restart: "arrow.triangle.2.circlepath"
        case .shutDown: "power"
        case .logOut: "rectangle.portrait.and.arrow.right"
        case .sleepDisplay: "display"
        case .screenSaver: "sparkles.tv"
        case .showDesktop: "menubar.dock.rectangle"
        case .hideOthers: "eye.slash"
        case .ejectAll: "eject.fill"
        case .playPause: "playpause.fill"
        case .nextTrack: "forward.end.fill"
        case .previousTrack: "backward.end.fill"
        case .quitAll: "xmark.rectangle.stack"
        case .switchWindows: "macwindow.on.rectangle"
        case .forceQuitApp: "xmark.octagon"
        case .showHiddenFiles: "eye"
        case .hideHiddenFiles: "eye.slash"
        case .toggleHiddenFiles: "eye.circle"
        case .muteMic: "mic.slash.fill"
        case .unmuteMic: "mic.fill"
        case .toggleMic: "mic.circle"
        }
    }

    /// Names the command for a global shortcut. Nil when it depends on what
    /// was typed. Written to disk, so these can't change.
    public var id: String? {
        switch self {
        case .lock: "mac:lock"
        case .sleep: "mac:sleep"
        case .emptyTrash: "mac:empty-trash"
        case .volumeUp: "mac:volume-up"
        case .volumeDown: "mac:volume-down"
        case .mute: "mac:mute"
        case .unmute: "mac:unmute"
        case .darkMode: "mac:dark"
        case .lightMode: "mac:light"
        case .toggleAppearance: "mac:appearance"
        case .wifi(let on): on ? "mac:wifi-on" : "mac:wifi-off"
        case .keepAwake(nil): "mac:keep-awake"
        case .allowSleep: "mac:allow-sleep"
        case .screenshot(let shot): "mac:screenshot-" + shot.rawValue
        case .window(let move): "window:" + move.rawValue
        case .restart: "mac:restart"
        case .shutDown: "mac:shut-down"
        case .logOut: "mac:log-out"
        case .sleepDisplay: "mac:display-off"
        case .screenSaver: "mac:screen-saver"
        case .showDesktop: "mac:show-desktop"
        case .hideOthers: "mac:hide-others"
        case .ejectAll: "mac:eject-all"
        case .playPause: "mac:play-pause"
        case .nextTrack: "mac:next-track"
        case .previousTrack: "mac:previous-track"
        case .quitAll: "mac:quit-all"
        case .switchWindows: "mac:switch-windows"
        case .showHiddenFiles: "mac:hidden-files-show"
        case .hideHiddenFiles: "mac:hidden-files-hide"
        case .toggleHiddenFiles: "mac:hidden-files"
        case .muteMic: "mac:mic-mute"
        case .unmuteMic: "mac:mic-unmute"
        case .toggleMic: "mac:mic"
        case .volume, .keepAwake, .quitApp, .forceQuitApp: nil
        }
    }

    /// What Usage counts it as: never the app's name or a typed value.
    public var usageName: String {
        switch self {
        case .volume: "Set Volume"
        case .keepAwake: "Keep Mac Awake"
        case .quitApp: "Quit an App"
        case .forceQuitApp: "Force Quit an App"
        default: title
        }
    }

    /// Sentences that mean exactly this command.
    private var phrases: [String] {
        switch self {
        case .lock: ["lock", "lock screen"]
        case .sleep: ["sleep", "go to sleep", "sleep now"]
        case .emptyTrash: ["empty trash", "empty bin", "take out trash", "clear trash"]
        case .volumeUp: ["volume up", "louder", "turn up volume", "turn volume up"]
        case .volumeDown: ["volume down", "quieter", "turn down volume", "turn volume down"]
        case .mute: ["mute", "mute sound", "mute volume"]
        case .unmute: ["unmute", "unmute sound", "unmute volume"]
        case .darkMode: ["dark mode", "turn on dark mode", "switch to dark mode", "turn off light mode"]
        case .lightMode: ["light mode", "turn on light mode", "switch to light mode", "turn off dark mode"]
        case .toggleAppearance: ["toggle dark mode", "toggle light mode", "toggle appearance", "switch light or dark mode"]
        case .wifi(true): ["wifi on", "turn on wifi", "turn wifi on", "enable wifi"]
        case .wifi(false): ["wifi off", "turn off wifi", "turn wifi off", "disable wifi"]
        case .keepAwake: ["keep awake", "stay awake", "dont sleep", "caffeinate"]
        case .allowSleep: ["let sleep again", "allow sleep", "stop keeping awake", "decaffeinate"]
        case .screenshot(.screen): ["screenshot", "take screenshot", "take a screenshot", "screenshot screen"]
        case .screenshot(.window): ["screenshot window", "screenshot a window", "take a screenshot of window", "take a screenshot of a window"]
        case .screenshot(.selection): ["screenshot selection", "screenshot a selection", "capture selection", "take a screenshot of a selection"]
        case .window(let move): move.phrases
        // "my", "mac" and "computer" are dropped before matching, so "restart my mac" is "restart".
        case .restart: ["restart", "reboot", "restart now"]
        case .shutDown: ["shut down", "shutdown", "power off", "turn off", "shut down now"]
        case .logOut: ["log out", "logout", "sign out", "log me out"]
        case .sleepDisplay: ["display off", "turn off display", "turn display off", "sleep display", "screen off", "turn off screen", "turn screen off"]
        case .screenSaver: ["screen saver", "screensaver", "start screen saver", "start screensaver"]
        case .showDesktop: ["show desktop", "reveal desktop"]
        case .hideOthers: ["hide others", "hide other apps", "hide all other apps", "hide everything else"]
        case .ejectAll: ["eject", "eject all", "eject all disks", "eject disks", "eject all drives", "eject drives", "eject everything"]
        case .playPause: ["play", "pause", "play pause", "play music", "pause music", "resume music", "toggle music"]
        case .nextTrack: ["next track", "next song", "skip track", "skip song", "skip"]
        case .switchWindows: ["switch windows", "switch window", "window switcher", "open windows", "all windows", "list windows"]
        case .quitAll: ["quit all", "quit all apps", "quit everything", "close all apps", "quit all applications"]
        case .previousTrack: ["previous track", "previous song", "last track", "last song", "go back a song"]
        case .showHiddenFiles: ["show hidden files", "show hidden", "show dot files", "show dotfiles", "show invisible files", "reveal hidden files"]
        case .hideHiddenFiles: ["hide hidden files", "hide hidden", "hide dot files", "hide dotfiles", "hide invisible files"]
        case .toggleHiddenFiles: ["toggle hidden files", "hidden files", "show or hide hidden files", "dot files", "dotfiles"]
        case .muteMic: ["mute mic", "mute microphone", "mic off", "microphone off", "turn off mic", "turn mic off", "turn off microphone", "mute input"]
        case .unmuteMic: ["unmute mic", "unmute microphone", "mic on", "microphone on", "turn on mic", "turn mic on", "turn on microphone", "unmute input"]
        case .toggleMic: ["toggle mic", "toggle microphone", "toggle mic mute", "mute or unmute microphone", "mute or unmute mic"]
        case .volume, .quitApp, .forceQuitApp: []
        }
    }

    /// Words that bring the command up without being a request for it.
    private var keywords: [String] {
        switch self {
        case .emptyTrash: ["trash"]
        case .volumeUp, .volumeDown: ["sound"]
        case .keepAwake: ["awake"]
        case .toggleAppearance: ["appearance"]
        case .window: ["move window"]
        case .playPause, .nextTrack, .previousTrack: ["music", "media"]
        case .shutDown, .restart: ["power"]
        case .sleepDisplay: ["display"]
        case .muteMic, .unmuteMic, .toggleMic: ["mic", "microphone"]
        case .showHiddenFiles, .hideHiddenFiles, .toggleHiddenFiles: ["hidden", "finder"]
        default: []
        }
    }

    // MARK: Matching

    public struct Match: Equatable, Sendable {
        public let command: MacCommand
        /// The words say this and nothing else, so Return can go to it.
        public let isExact: Bool
    }

    private static let fillers: Set<String> = ["please", "my", "the", "this", "mac", "macs", "computer"]

    /// "Turn off my Wi-Fi" and "turn off wifi" are the same request.
    static func normalize(_ text: String) -> String {
        text.lowercased().replacingOccurrences(of: "wi-fi", with: "wifi")
            .filter { !"'’.,!?%".contains($0) }
            .split(whereSeparator: \.isWhitespace).map(String.init).filter { !fillers.contains($0) }.joined(separator: " ")
    }

    private static let table: [(command: MacCommand, phrases: [String], searchable: [String])] = fixed.map { command in
        let phrases = command.phrases.map(normalize)
        return (command, phrases, phrases + command.keywords + [normalize(command.title)])
    }

    /// - Parameter running: names of the apps that could be quit.
    public static func matches(_ query: String, running: [String] = [], limit: Int = 2) -> [Match] {
        guard query.count >= 3, query.count <= 80 else { return [] }
        let text = normalize(query)
        guard text.count >= 3 else { return [] }
        if let command = stated(text) ?? quitting(query, running: running) { return [Match(command: command, isExact: true)] }
        if let exact = table.first(where: { $0.phrases.contains(text) }) { return [Match(command: exact.command, isExact: true)] }
        return table.filter { $0.searchable.contains { $0.hasPrefix(text) } }.prefix(limit).map { Match(command: $0.command, isExact: false) }
    }

    /// Commands that carry a value: "volume 30", "keep awake for 2 hours".
    private static func stated(_ text: String) -> MacCommand? {
        var words = text.split(separator: " ").map(String.init)
        if words.last == "percent" { words.removeLast() }
        if ["set", "turn"].contains(words.first) { words.removeFirst() }
        if let first = words.first, ["volume", "sound"].contains(first) {
            var rest = Array(words.dropFirst())
            if let word = rest.first, ["up", "down"].contains(word), rest.count > 1 { rest.removeFirst() }
            if rest.first == "to" || rest.first == "at" { rest.removeFirst() }
            guard rest.count == 1 else { return nil }
            if ["max", "full"].contains(rest[0]) { return .volume(100) }
            if let level = Int(rest[0]), (0...100).contains(level) { return .volume(level) }
            return nil
        }
        for start in MacCommand.keepAwake(minutes: nil).phrases where text.hasPrefix(start + " ") {
            guard let seconds = DurationParser.seconds(from: String(text.dropFirst(start.count + 1))),
                  (60...86_400).contains(seconds) else { return nil }
            return .keepAwake(minutes: seconds / 60)
        }
        return nil
    }

    private static func quitting(_ query: String, running: [String]) -> MacCommand? {
        var words = query.split(whereSeparator: \.isWhitespace).map { $0.lowercased() }
        var forced = false
        if words.count >= 3, words[0] == "force", words[1] == "quit" {
            forced = true
            words.removeFirst()
        } else if words.first == "kill" {
            forced = true
        }
        guard words.count >= 2, forced || ["quit", "close"].contains(words[0]) else { return nil }
        let name = words.dropFirst().joined(separator: " ")
        func command(_ app: String) -> MacCommand { forced ? .forceQuitApp(app) : .quitApp(app) }
        if let exact = running.first(where: { $0.lowercased() == name }) { return command(exact) }
        guard name.count >= 2 else { return nil }
        let found = running.filter { $0.lowercased().hasPrefix(name) }
        // Two apps that both start this way: wait for another letter.
        return found.count == 1 ? command(found[0]) : nil
    }
}
