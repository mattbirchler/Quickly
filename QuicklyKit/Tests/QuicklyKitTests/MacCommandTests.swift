import Testing
@testable import QuicklyKit

struct MacCommandTests {
    private func exact(_ query: String, running: [String] = []) -> MacCommand? {
        let found = MacCommand.matches(query, running: running)
        return found.first?.isExact == true ? found[0].command : nil
    }

    @Test func plainRequestsAreUnderstood() {
        let cases: [(String, MacCommand)] = [
            ("lock", .lock), ("Lock my screen", .lock), ("lock the mac", .lock), ("sleep", .sleep), ("sleep my mac", .sleep),
            ("empty the trash", .emptyTrash), ("volume 30", .volume(30)), ("set the volume to 45%", .volume(45)),
            ("turn the volume down to 10 percent", .volume(10)), ("volume up", .volumeUp), ("mute", .mute),
            ("dark mode", .darkMode), ("turn off dark mode", .lightMode), ("turn off Wi-Fi", .wifi(false)), ("wifi on", .wifi(true)),
            ("keep awake", .keepAwake(minutes: nil)), ("keep my mac awake for 2 hours", .keepAwake(minutes: 120)),
            ("don't sleep for 30 minutes", .keepAwake(minutes: 30)), ("keep the mac awake for an hour and a half", .keepAwake(minutes: 90)),
            ("take a screenshot", .screenshot(.screen)), ("screenshot a window", .screenshot(.window)),
            ("restart my mac", .restart), ("shut down", .shutDown), ("shutdown the computer", .shutDown), ("log out", .logOut),
            ("turn off the display", .sleepDisplay), ("screensaver", .screenSaver), ("show desktop", .showDesktop),
            ("hide others", .hideOthers), ("eject all", .ejectAll), ("eject", .ejectAll), ("pause", .playPause),
            ("quit all", .quitAll), ("quit all apps", .quitAll), ("restore window", .window(.restore)), ("next track", .nextTrack), ("previous song", .previousTrack),
            ("mute mic", .muteMic), ("turn off my microphone", .muteMic), ("unmute mic", .unmuteMic), ("toggle mic", .toggleMic),
            ("show hidden files", .showHiddenFiles), ("hide hidden files", .hideHiddenFiles), ("hidden files", .toggleHiddenFiles), ("unmute", .unmute),
        ]
        for (query, command) in cases { #expect(exact(query) == command, "\(query)") }
    }

    /// A request that says more than a command can do goes to a skill.
    @Test func anythingMoreIsLeftAlone() {
        for query in ["sleep in 20 minutes", "switch to dark mode at sunset", "take a screenshot in 5 seconds", "volume 300", "volume",
                      "lock the door", "restart in an hour", "shut down at 11 pm", "eject backup drive", "play jazz", "turn off wifi for an hour", "keep awake until friday", "mac", "the", "my mac"] {
            #expect(exact(query) == nil, "\(query)")
        }
    }

    @Test func partOfANameOffersWithoutClaiming() {
        #expect(MacCommand.matches("loc") == [.init(command: .lock, isExact: false)])
        #expect(MacCommand.matches("trash") == [.init(command: .emptyTrash, isExact: false)])
        #expect(MacCommand.matches("scr").count == 2)
        #expect(MacCommand.matches("lo").isEmpty)
        #expect(MacCommand.matches("safari").isEmpty)
    }

    @Test func onlyRunningAppsCanBeQuit() {
        let running = ["Safari", "Slack", "Messages", "Mail"]
        #expect(exact("quit safari", running: running) == .quitApp("Safari"))
        #expect(exact("close mess", running: running) == .quitApp("Messages"))
        #expect(exact("quit m", running: running) == nil)
        #expect(exact("quit xcode", running: running) == nil)
        #expect(exact("quit", running: running) == nil)
        #expect(exact("force quit safari", running: running) == .forceQuitApp("Safari"))
        #expect(exact("kill slack", running: running) == .forceQuitApp("Slack"))
        #expect(exact("kill xcode", running: running) == nil)
        #expect(MacCommand.forceQuitApp("Secret Project").usageName == "Force Quit an App")
    }

    @Test func idsAndTitlesAreUnique() {
        let ids = MacCommand.fixed.compactMap(\.id)
        #expect(ids.count == MacCommand.fixed.count)
        #expect(Set(ids).count == ids.count)
        #expect(Set(MacCommand.fixed.map(\.title)).count == ids.count)
        #expect(MacCommand.quitApp("Secret Project").usageName == "Quit an App")
    }
}
