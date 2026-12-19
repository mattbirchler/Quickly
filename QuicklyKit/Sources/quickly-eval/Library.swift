import QuicklyKit

/// A starter library to test routing against: the kinds of skills a
/// launcher collects in its first weeks.
enum StarterLibrary {
    private static func skill(_ id: String, _ title: String, _ description: String, _ parameters: [SkillParameter], _ summary: String,
                              _ examples: [String]) -> SkillManifest {
        SkillManifest(id: id, title: title, description: description, parameters: parameters, summaryTemplate: summary, examples: examples)
    }

    private static func choice(_ name: String, _ values: [String], default value: String? = nil) -> SkillParameter {
        SkillParameter(name: name, type: .choice, default: value.map { .string($0) }, values: values)
    }

    private static func number(_ name: String, _ range: ClosedRange<Double>, default value: Int? = nil) -> SkillParameter {
        SkillParameter(name: name, type: .integer, default: value.map { .integer($0) }, min: range.lowerBound, max: range.upperBound)
    }

    private static func text(_ name: String) -> SkillParameter {
        SkillParameter(name: name, type: .string)
    }

    static let skills: [SkillManifest] = [
        skill("power-after-delay", "Power action after a delay", "Shut down, restart or sleep this Mac after a number of minutes.",
              [choice("action", ["shutdown", "restart", "sleep"], default: "shutdown"), number("minutes", 0...1440, default: 10)],
              "{action} this Mac in {minutes} minutes",
              ["turn off my computer in 10 minutes", "restart in an hour", "sleep my mac in 20 minutes"]),
        skill("set-volume", "Set the volume", "Set this Mac's output volume to a level from 0 to 100.",
              [number("level", 0...100, default: 50)], "Set the volume to {level}",
              ["set volume to 30", "volume 80 percent", "turn the sound down to 10"]),
        skill("appearance", "Switch light and dark mode", "Switch this Mac to dark mode or light mode, or flip between them.",
              [choice("mode", ["dark", "light", "toggle"], default: "toggle")], "Switch appearance: {mode}",
              ["dark mode", "switch to light mode", "toggle dark mode"]),
        skill("empty-trash", "Empty the Trash", "Empty the Trash in Finder.", [], "Empty the Trash",
              ["empty the trash", "take out the trash", "clear my trash"]),
        skill("countdown-timer", "Countdown timer", "Show a timer that counts down a number of minutes, with an optional label.",
              [number("minutes", 1...600, default: 5), text("label")], "Start a {minutes} minute timer",
              ["4 minute tea timer", "timer for 25 minutes", "set a 10 minute timer called laundry"]),
        skill("wifi", "Turn Wi-Fi on or off", "Turn this Mac's Wi-Fi on or off.",
              [choice("state", ["on", "off"])], "Turn Wi-Fi {state}", ["turn off wifi", "wifi on", "disable wi-fi"]),
        skill("bluetooth", "Turn Bluetooth on or off", "Turn this Mac's Bluetooth on or off.",
              [choice("state", ["on", "off"])], "Turn Bluetooth {state}", ["turn bluetooth off", "bluetooth on", "enable bluetooth"]),
        skill("focus", "Do Not Disturb", "Turn Do Not Disturb on or off, optionally for a number of minutes.",
              [choice("state", ["on", "off"], default: "on"), number("minutes", 0...1440)], "Turn Do Not Disturb {state}",
              ["do not disturb for 30 minutes", "turn on dnd", "turn off do not disturb"]),
        skill("screenshot", "Take a screenshot", "Take a screenshot of the whole screen, a window, or a selection, after a delay in seconds.",
              [choice("target", ["screen", "window", "selection"], default: "screen"), number("delay", 0...60, default: 0)],
              "Take a screenshot of the {target}", ["screenshot the window", "take a screenshot in 5 seconds", "capture a selection"]),
        skill("keep-awake", "Keep the Mac awake", "Stop this Mac from sleeping for a number of minutes.",
              [number("minutes", 1...1440, default: 60)], "Keep this Mac awake for {minutes} minutes",
              ["keep my mac awake for 2 hours", "don't sleep for 30 minutes", "caffeinate for an hour"]),
        skill("quit-app", "Quit an app", "Quit a running app by name, or every app.",
              [text("app")], "Quit {app}", ["quit safari", "close slack", "quit all apps"]),
        skill("say-text", "Say something out loud", "Speak a piece of text with the Mac's voice.",
              [text("text")], "Say “{text}”", ["say hello world", "read this out loud: dinner is ready", "speak the words good morning"]),
        skill("lock-screen", "Lock the screen", "Lock this Mac's screen right away.", [], "Lock the screen",
              ["lock my screen", "lock the mac", "lock"]),
        skill("brightness", "Set the display brightness", "Set the display's brightness to a level from 0 to 100.",
              [number("level", 0...100, default: 50)], "Set brightness to {level}",
              ["brightness 70", "dim the screen to 20 percent", "set display brightness to full"]),
        skill("new-note", "New note", "Make a new note in the Notes app with some text.",
              [text("text")], "New note: {text}", ["note: buy milk", "make a note that the wifi password changed", "new note call the dentist"]),
    ]
}
