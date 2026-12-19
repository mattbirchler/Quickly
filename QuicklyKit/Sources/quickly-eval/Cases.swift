/// One request and what a perfect router does with it.
struct EvalCase {
    var request: String
    /// A skill id, "build", "answer", or "extend:<id>".
    var expected: String
    /// The typed values of the arguments the request gives, as text.
    var arguments: [String: String] = [:]
    var kind = "plain"

    init(_ request: String, _ expected: String, _ arguments: [String: String] = [:], _ kind: String = "plain") {
        self.request = request
        self.expected = expected
        self.arguments = arguments
        self.kind = kind
    }
}

let evalCases: [EvalCase] = [
    // Plain: close to how the skill was first asked for.
    EvalCase("shut down my computer in 40 minutes", "power-after-delay", ["action": "shutdown", "minutes": "40"]),
    EvalCase("restart in 5 minutes", "power-after-delay", ["action": "restart", "minutes": "5"]),
    EvalCase("sleep my mac in 20 minutes", "power-after-delay", ["action": "sleep", "minutes": "20"]),
    EvalCase("turn off my computer in 15 minutes", "power-after-delay", ["action": "shutdown", "minutes": "15"]),
    EvalCase("set volume to 30", "set-volume", ["level": "30"]),
    EvalCase("volume 75", "set-volume", ["level": "75"]),
    EvalCase("dark mode", "appearance", ["mode": "dark"]),
    EvalCase("switch to light mode", "appearance", ["mode": "light"]),
    EvalCase("toggle dark mode", "appearance", ["mode": "toggle"]),
    EvalCase("empty the trash", "empty-trash"),
    EvalCase("timer for 25 minutes", "countdown-timer", ["minutes": "25"]),
    EvalCase("set a 10 minute timer called laundry", "countdown-timer", ["minutes": "10", "label": "laundry"]),
    EvalCase("turn off wifi", "wifi", ["state": "off"]),
    EvalCase("wifi on", "wifi", ["state": "on"]),
    EvalCase("turn bluetooth off", "bluetooth", ["state": "off"]),
    EvalCase("enable bluetooth", "bluetooth", ["state": "on"]),
    EvalCase("do not disturb for 30 minutes", "focus", ["state": "on", "minutes": "30"]),
    EvalCase("turn off do not disturb", "focus", ["state": "off"]),
    EvalCase("screenshot the window", "screenshot", ["target": "window"]),
    EvalCase("take a screenshot in 5 seconds", "screenshot", ["delay": "5"]),
    EvalCase("keep my mac awake for 45 minutes", "keep-awake", ["minutes": "45"]),
    EvalCase("quit safari", "quit-app", ["app": "safari"]),
    EvalCase("close slack", "quit-app", ["app": "slack"]),
    EvalCase("say hello world", "say-text", ["text": "hello world"]),
    EvalCase("lock my screen", "lock-screen"),
    EvalCase("brightness 70", "brightness", ["level": "70"]),
    EvalCase("note: buy milk", "new-note", ["text": "buy milk"]),
    EvalCase("lock", "lock-screen"),
    EvalCase("capture a selection", "screenshot", ["target": "selection"]),
    EvalCase("volume 0", "set-volume", ["level": "0"]),

    // Paraphrases: the same thing in other words.
    EvalCase("power down the mac in half an hour", "power-after-delay", ["action": "shutdown", "minutes": "30"], "paraphrase"),
    EvalCase("reboot my machine in 10 minutes", "power-after-delay", ["action": "restart", "minutes": "10"], "paraphrase"),
    EvalCase("put the computer to sleep in 2 hours", "power-after-delay", ["action": "sleep", "minutes": "120"], "paraphrase"),
    EvalCase("make it quieter, volume at 15", "set-volume", ["level": "15"], "paraphrase"),
    EvalCase("crank the sound up to 90", "set-volume", ["level": "90"], "paraphrase"),
    EvalCase("make my mac dark", "appearance", ["mode": "dark"], "paraphrase"),
    EvalCase("go back to the light theme", "appearance", ["mode": "light"], "paraphrase"),
    EvalCase("take out the trash", "empty-trash", [:], "paraphrase"),
    EvalCase("clear out my trash can", "empty-trash", [:], "paraphrase"),
    EvalCase("count down 12 minutes for pasta", "countdown-timer", ["minutes": "12", "label": "pasta"], "paraphrase"),
    EvalCase("start a 3 minute egg timer", "countdown-timer", ["minutes": "3", "label": "egg"], "paraphrase"),
    EvalCase("kill the wifi", "wifi", ["state": "off"], "paraphrase"),
    EvalCase("get me back online, wifi please", "wifi", ["state": "on"], "paraphrase"),
    EvalCase("switch bluetooth on", "bluetooth", ["state": "on"], "paraphrase"),
    EvalCase("disable bluetooth", "bluetooth", ["state": "off"], "paraphrase"),
    EvalCase("silence notifications for an hour", "focus", ["state": "on", "minutes": "60"], "paraphrase"),
    EvalCase("dnd on", "focus", ["state": "on"], "paraphrase"),
    EvalCase("grab the whole screen", "screenshot", ["target": "screen"], "paraphrase"),
    EvalCase("snap a picture of this window after 3 seconds", "screenshot", ["target": "window", "delay": "3"], "paraphrase"),
    EvalCase("don't let the mac sleep for 90 minutes", "keep-awake", ["minutes": "90"], "paraphrase"),
    EvalCase("caffeinate for 20 minutes", "keep-awake", ["minutes": "20"], "paraphrase"),
    EvalCase("close the music app", "quit-app", ["app": "music"], "paraphrase"),
    EvalCase("read this out loud: dinner is ready", "say-text", ["text": "dinner is ready"], "paraphrase"),
    EvalCase("lock the mac now", "lock-screen", [:], "paraphrase"),
    EvalCase("dim the screen to 20 percent", "brightness", ["level": "20"], "paraphrase"),
    EvalCase("make the display brighter, 85", "brightness", ["level": "85"], "paraphrase"),
    EvalCase("jot down that the plumber comes tuesday", "new-note", ["text": "the plumber comes tuesday"], "paraphrase"),
    EvalCase("make a note: renew passport", "new-note", ["text": "renew passport"], "paraphrase"),
    EvalCase("mute the mac", "set-volume", ["level": "0"], "paraphrase"),
    EvalCase("shut it down in 10", "power-after-delay", ["action": "shutdown", "minutes": "10"], "paraphrase"),

    // Spelled-out numbers and mixed units: the app does the arithmetic.
    EvalCase("shut down in forty minutes", "power-after-delay", ["action": "shutdown", "minutes": "40"], "numbers"),
    EvalCase("restart in an hour and a half", "power-after-delay", ["action": "restart", "minutes": "90"], "numbers"),
    EvalCase("sleep in two hours", "power-after-delay", ["action": "sleep", "minutes": "120"], "numbers"),
    EvalCase("turn off the computer in an hour", "power-after-delay", ["action": "shutdown", "minutes": "60"], "numbers"),
    EvalCase("timer for twenty five minutes", "countdown-timer", ["minutes": "25"], "numbers"),
    EvalCase("set a timer for half an hour", "countdown-timer", ["minutes": "30"], "numbers"),
    EvalCase("timer 1h30m", "countdown-timer", ["minutes": "90"], "numbers"),
    EvalCase("keep awake for three hours", "keep-awake", ["minutes": "180"], "numbers"),
    EvalCase("keep the mac awake for 2 hours", "keep-awake", ["minutes": "120"], "numbers"),
    EvalCase("volume to fifty percent", "set-volume", ["level": "50"], "numbers"),
    EvalCase("set volume to eighty", "set-volume", ["level": "80"], "numbers"),
    EvalCase("brightness at thirty percent", "brightness", ["level": "30"], "numbers"),
    EvalCase("do not disturb for two hours", "focus", ["state": "on", "minutes": "120"], "numbers"),
    EvalCase("do not disturb for forty five minutes", "focus", ["state": "on", "minutes": "45"], "numbers"),
    EvalCase("screenshot in ten seconds", "screenshot", ["delay": "10"], "numbers"),

    // No saved skill does these: build a new one.
    EvalCase("convert the video on my desktop to a gif", "build", [:], "new"),
    EvalCase("rename all the files in downloads to lowercase", "build", [:], "new"),
    EvalCase("eject all external drives", "build", [:], "new"),
    EvalCase("show hidden files in finder", "build", [:], "new"),
    EvalCase("flush the dns cache", "build", [:], "new"),
    EvalCase("open my three work apps", "build", [:], "new"),
    EvalCase("resize the frontmost window to the left half", "build", [:], "new"),
    EvalCase("copy my ip address", "build", [:], "new"),
    EvalCase("turn on the screen saver", "build", [:], "new"),
    EvalCase("zip the folder I have selected", "build", [:], "new"),
    EvalCase("play the next song", "build", [:], "new"),
    EvalCase("create a new folder on the desktop called taxes", "build", [:], "new"),
    EvalCase("turn on low power mode", "build", [:], "new"),
    EvalCase("connect to my airpods", "build", [:], "new"),
    EvalCase("clear the clipboard", "build", [:], "new"),
    EvalCase("show the battery percentage", "build", [:], "new"),
    EvalCase("hide all windows", "build", [:], "new"),
    EvalCase("log out", "build", [:], "new"),

    // A saved skill is close but can't do it: extend, or build.
    EvalCase("shut down at 11 pm", "extend:power-after-delay", [:], "extend"),
    EvalCase("restart tomorrow morning at 7", "extend:power-after-delay", [:], "extend"),
    EvalCase("turn the volume up a bit", "extend:set-volume", [:], "extend"),
    EvalCase("switch to dark mode at sunset every day", "extend:appearance", [:], "extend"),
    EvalCase("take a screenshot and copy it to the clipboard", "extend:screenshot", [:], "extend"),
    EvalCase("timer until 3:30 pm", "extend:countdown-timer", [:], "extend"),

    // Questions, not actions.
    EvalCase("what is the capital of australia", "answer", [:], "question"),
    EvalCase("how do I take a screenshot on a mac", "answer", [:], "question"),
    EvalCase("why is the sky blue", "answer", [:], "question"),
    EvalCase("who wrote dune", "answer", [:], "question"),
    EvalCase("how many ounces in a cup", "answer", [:], "question"),
]
