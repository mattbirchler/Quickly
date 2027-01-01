# Quickly

A keyboard-first Mac launcher that opens apps and runs errands. Quickly is a working name.

**[Download Quickly](https://github.com/mattbirchler/Quickly/releases/latest/download/Quickly.dmg)** (macOS 26 or later), open it and drag Quickly to Applications. It updates itself from there.

Press a global hotkey, type a few letters, and switch to an app. Build a panel visually or describe a custom skill to Claude Code.

What works today:

- **What It Does.** The first page of Settings lists every feature in plain words. Click an example to open Quickly with it typed. Nothing runs until you press Return. When you add a feature, add it to `GuideSettings.swift`.
- **Typos.** When nothing matches, one swapped, extra or missing letter still finds the app: "chrmoe" is Chrome. "prefs" and "preferences" find System Settings.
- **Calculation history.** Every answer you copy is kept, up to 50. Type "calc history" to see them, add a word to narrow the list, and press Return to copy one again. It follows the launcher history switch in **Settings → General**, and the answers stay in `~/Library/Application Support/Quickly/calculations.json`.
- **Bitcoin and Ethereum.** "1 btc", "100 usd in eth" and "2 bitcoin in eur" convert with a price from CoinGecko. Quickly asks for the prices only when you type a coin, and never sends the amount.
- **Updates.** The notarized release checks for a new version once a day and asks before installing it. Type "check for updates" to look now. A copy you build yourself never updates itself.
- **Move to another Mac.** **Settings → General → Export** writes one file with your snippets, quicklinks, web searches, aliases, shortcuts, themes, Home and switches. **Import** replaces those and restarts Quickly. History, usage, clipboard, connections and skill trust never go in the file.
- **Switch windows.** Type "windows" to list every app's open windows, with the app you were in first. Words after it narrow the list by title or app: "windows invoice". Return brings that window forward, out of the Dock if it was minimized. It reads titles through Accessibility, so it needs that permission and not Screen Recording.
- **Links to Quickly.** Other apps and scripts can open Quickly with a `quickly://` link: `quickly://search?q=5%20km%20in%20mi` opens the launcher with that typed in, and `quickly://emoji`, `quickly://clipboard`, `quickly://windows`, `quickly://settings`, `quickly://skills` and `quickly://usage` open those. A link only shows something. It never presses Return for you, since any web page can open a link.
- **Apple Shortcuts.** Your shortcuts are results. Type a name and press Return to run one in the background. **⌘K** has **Edit in Shortcuts** and **Set Alias**. Quickly reads the list when it starts and again as the launcher opens, at most every five minutes.
- **Snippets.** Save text you type often under **Settings → Search → Add Snippet**. Type its name or keyword in the launcher and press Return to paste it where you were typing. `{date}`, `{time}` and `{clipboard}` are filled in as it’s pasted. In clipboard history, **⌘K → Save as Snippet** keeps a copy for good. Snippets live in `~/Library/Application Support/Quickly/snippets.json`, and only their names and keywords are searched. Quickly doesn’t watch what you type in other apps, so there’s nothing that expands as you type.
- **Quicklinks.** Save a page, a folder or an app’s own link under **Settings → Search → Add Quicklink**, then open it by name or keyword.
- **Launcher.** Apps, System Settings panes, folders like Downloads and Documents, web addresses, math, unit conversion, and files by name. Option-Space opens it. Veil uses an opaque surface in light and dark mode. A new prompt appears each time the launcher opens, with all 12 phrases shown before any repeat.
- **Welcome.** A new install opens with the shortcut to try, Accessibility, opening at login and three examples. See it again with **Show Welcome** on the first page of Settings.
- **Xcode's own tools.** Icon Composer, Instruments, FileMerge and the other apps inside Xcode open by name. With more than one Xcode installed, each Xcode is listed and the extra copies of its tools are labeled, such as "Icon Composer (Xcode-beta)".
- **Mac commands.** Lock, sleep, restart, shut down, log out, empty the Trash, eject disks, volume, play and pause, Wi-Fi, dark mode, muting the microphone, showing hidden files in Finder, keep awake, screenshots, show the desktop, hide other apps, and quitting or force quitting an app, with no skill or Claude involved.
- **Windows.** Move the front window to a half, third, two thirds or quarter of the screen, maximize it, center it, send it to the next or previous display, make it full screen or minimize it. "restore window" puts it back where it was before Quickly moved it.
- **Quick answers.** Math, units, time zones, dates and currency.
- **Your day.** Type `today`, `tomorrow`, `this week` or `next meeting`. Return joins a call that's about to start.
- **Launcher history.** Press ↑ on the first result or an empty launcher to recall an earlier entry. Keep pressing ↑ for older entries, or ↓ for newer ones and your original draft. Edit the text or press Return to use it. Quickly keeps the last 50 distinct submissions on this Mac. Clear history or turn it off in **Settings → General → Launcher history**.
- **Dictation.** Hold Space after pressing Option-Space, speak, then release Space. If you change your launcher shortcut, hold that shortcut instead. For hands-free dictation, click the microphone or press Command-D in Quickly, then repeat to finish. Escape cancels. A preview appears as you speak, and slides along to keep your latest words in view. The final text replaces the selection in one edit and waits for you to pick a result.
- **Appearance.** Settings → General follows the system by default. Ember is the default theme: a near-black panel lit in a warm orange, after Dict. `theme Phosphor`, `Glacier`, `Ultraviolet` and `Graphite` are Dict’s other schemes, and `theme Silver` or `theme Ice` bring back the cooler ones. Small capital labels use Chakra Petch, Dict’s label font. Type `theme` to customize Quickly or preview a new design with `theme warm paper with serif type`.
- **Emoji picker.** Control-Command-Space, or type `:` in the launcher. Picks paste into the app in front, and the emoji flies to where it lands when that app says where its insertion point is. Tab steps through the sections, and Option-Return shows every version: person, woman or man, in each skin tone. Search handles typos (`rokcet`), everyday words (`ship it`, `usa`) and typed faces (`:)`, `<3`).
- **Clipboard history.** Control-Shift-V, or type `clip`. Search text, links, images and files you copied, and press Return to paste one again.
- **Edit selected text.** Select text in any app, open Quickly and type a change: "fix the grammar", "translate to Spanish", "uppercase". Apple's on-device model does it, and you see the result before it replaces anything.
- **Menu search.** Type a command from the app you're in, like "export pdf", and press Return to choose it. Start with `>` to search only the menus.
- **Skills.** Type a request ("turn off my computer in 10 minutes") and choose Ask Claude. Claude Code writes a small script in a locked-down session that can't run anything. You read it on a review card, then run it. Next time, the same kind of request reuses the skill with new values.
- **Panel skills.** Requests that want something on screen ("a 4-minute tea timer with big green numbers") become a small floating panel drawn with HTML, with direct networking off by default.
- **Status in the logo.** The logo in the launcher and the menu bar shows what Quickly is doing. The ring turns while Claude builds, empties during a countdown, becomes sound bars while you dictate, and breaks when something fails. The pointer steps aside while Quickly is busy and returns when it needs you. The menu lists questions, reviews and failures. Opening the menu or Activity clears a failure.
- **Skills window.** Browse, run, edit in your own editor, duplicate, export and import skills, and see build and run history.
- **Values in the query.** Type "sleep my mac in 20 minutes" and the skill's row already reads "Sleep this Mac in 20 minutes". Numbers, lengths of time and choice words are read on this Mac with no model, so a trusted skill runs the moment you press Return.
- **Aliases and fallbacks.** Give any app or skill a short keyword from ⌘K. When nothing matches, Quickly offers Spotlight and your own list of web searches before Ask Claude.
- **Usage.** Type `usage` to see what you did with Quickly each month and year: apps opened, skills run, emoji picked and more. Counts stay on this Mac.
- **Health Check.** Type `doctor` to see every permission, Claude Code and your shortcuts on one screen, each with a button to fix it.

Quickly only ever launches the `claude` command you installed and signed in to. It never reads your sign-in, and nothing Claude writes runs until you have seen it.

## Build and run

Needs Xcode 27 and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

    make run       # development build, with a timing line in the panel
    make install   # optimized build copied to /Applications
    make test      # QuicklyKit's unit tests
    make bench     # opens the launcher 40 times, types 450 queries, prints timings, fails over budget

To measure how well requests are matched to skills (104 test requests):

    cd QuicklyKit && swift run quickly-eval apple          # Apple's on-device model
    cd QuicklyKit && swift run quickly-eval claude haiku   # Claude, through the claude command

Option-Space opens the launcher. Change it under Settings in the menu bar item.

To sign with your own team, put `DEVELOPMENT_TEAM` and `QUICKLY_BUNDLE_PREFIX` in `Config/Local.xcconfig`.

## Releasing

    make notarize                              # Developer ID build, notarized, as a zip and a disk image in build/notarized/
    make publish NOTES=notes.md [VERSION=0.2]  # ships it to everyone through Sparkle
    make publish NOTES=notes.md DRY_RUN=1      # the same, but uploads and commits nothing

- Notarizing needs a Developer ID Application certificate in the keychain and `fastlane/.env` (gitignored) with an App Store Connect API key: `ASC_KEY_ID`, `ASC_ISSUER_ID` and `ASC_KEY_PATH`.
- `make publish` bumps the build number in a commit named like `0.2 build 7`, notarizes, signs the zip with Quickly's Sparkle key (keychain account `quickly`) and uploads it to a GitHub release on this repo. Then it adds the release to `appcast.xml` at the top of the repo, which is the feed every copy reads. Pushing the feed is the moment people see the update.
- `NOTES` is a short Markdown file written for people. It shows in the update window and on the release page.
- Only a copy signed with Developer ID updates itself (`Updates.swift`). A `make install` build is signed with Apple Development, and swapping one for the other makes macOS drop the Accessibility permission. Moving from a local build to the release means granting Accessibility once more.
- The Sparkle private key lives only in the keychain of the Mac that made it. Back it up with `vendor/sparkle/bin/generate_keys --account quickly -x file`, because an update signed with any other key is refused.

## Actions

Press **⌘K** or click the ⌘K button to see actions for the selected result. Type to filter, use ↑ and ↓ to select, and press Return. Escape or ⌘K takes you back to your original query.

- Apps can be opened, quit, hidden or force quit when running, pinned, assigned a global shortcut, or revealed in Finder. Quit sends the app its normal quit request. Force Quit doesn’t ask the app, so unsaved work is lost.
- Skills can be run, reviewed, pinned, customized, assigned shortcuts, or opened in the library or editor. The same trust and input checks apply.
- Files, web pages, events, emoji, answers, running panels, review cards, and Activity entries offer their own actions. With nothing selected, ⌘K shows Quickly commands.

Type **quit**, **restart** or **check for updates** and press Return on **Quit Quickly**, **Restart Quickly** or **Check for Updates**. They're local to the app. Quitting and restarting ask first if they would interrupt a running skill, panel, or build.

## Mac commands and windows

Type what you want: "lock", "volume 30", "turn off wifi", "keep my mac awake for 2 hours", "take a screenshot", "quit slack", "left half", "next display". Press **⌘K** on a command and choose **Set Keyboard Shortcut** to run it from anywhere. Commands that depend on what you typed, like a volume level, can't have one.

- Quickly only claims a request when a command does all of it. "Sleep in 20 minutes" still goes to a skill, and your own skill comes first when it understands the words.
- Restart, shut down and log out show the same dialog the Apple menu does, so there’s a minute to cancel. "restart" on its own is still **Restart Quickly**, with **Restart Mac** under it. "restart my mac" picks the Mac.
- "quit all" asks every open app except Finder to quit, the way ⌘Q does, so an app with unsaved work still asks.
- "force quit safari" or "kill safari" ends an app without asking it. Play, pause and next press the keyboard’s media keys, which needs Accessibility.
- "mute mic" uses the microphone's own mute switch, or sets its input level to zero when it has none, so every app hears silence. Some USB microphones have neither, and Quickly says so. "hidden files" shows or hides dot files in Finder, which restarts Finder.
- Emptying the Trash always asks first. Keeping the Mac awake shows on Home until it ends, and stops when Quickly quits.
- Windows need Accessibility. Screenshots need Screen Recording and go where ⇧⌘3 saves them. Dark mode and the Trash ask for Automation the first time.
- Commands live in `MacCommand` and window positions in `WindowMove`, both in QuicklyKit. A command's `id` is saved with its shortcut, so don't rename one.

## Giving selected text to a skill

Select text, open Quickly and pick a skill that takes it. Its row says **Uses selected text**, and the review card opens with the text filled in, so ⌘↩ is all that's left. A keyboard shortcut on the skill does the same without the launcher.

- With no skill for the job, ask for one: "make a calendar event from this". Claude is told that some text is selected, never what it says, and builds a skill that takes it. Your text is waiting on the card when the skill is ready.
- For a skill that takes text but wasn't made for this, press **⌘K** and choose **Use Selected Text**.
- These runs always show the card, even for a trusted skill, and stay out of Activity and Usage. A skill that uses the network can send the text it's given, so check its access on the card.
- Up to 10,000 bytes. The text is only in memory: until the launcher closes, or until you've dealt with the build that asked for it.

In a manifest, this is `"context": "selection"` on a plain string.

## Searching menus

Type the name of any command in the front app's menu bar and press Return. Each result shows the app's icon, the menu it's in and its keyboard shortcut.

- Words can be in any order and can include the menu's name: "view zoom". Every word has to match.
- Apps, Mac commands and skills still come first when they match. A menu command is picked when nothing else matches, or when you type its whole name.
- Start with `>` to search only the menus. `>` on its own lists the first few.
- Commands that are dimmed in the app are left out, and so are the Apple and Services menus.
- Before choosing a command, Quickly finds it again and checks it's still the same one. If it has gone or been dimmed, nothing happens and a notification says so.

This needs Accessibility. Quickly reads the menus in the background once you've typed two characters, which takes well under half a second in most apps. A slow app gets three seconds, and then you see what it had time to give. The names stay in memory and are never saved or logged.

Matching is in `MenuCommand` in QuicklyKit. `MenuReader` reads and presses.

## Quick answers

- **Math.** The usual operators, percentages ("200 + 15%", "20% off 80"), "half of 90", factorials ("10!"), remainders ("17 % 5"), scientific notation ("1e6"), and hex and binary ("0xff", "255 in hex", "10 to binary").
- **Units.** "5 km in mi", "72 f in c", and amounts in two units at once: "5 feet 10 inches in cm", "5'10\" in cm", "2 hours 30 minutes in minutes".
- **Time zones.** "time in tokyo", "3pm est to pst". "3pm London" is 3 PM there. "3pm in London" converts 3 PM here.
- **Dates.** "days until march 1", "weeks since june 3", "45 days from today", "what day is july 4". "march 1 + 90 days" counts from a date. "what time is it", "today's date" and "week number" answer for right now.
- **Unix time.** "unix time" gives the seconds since 1970. Paste one, in seconds or milliseconds, to read it as a date.
- **Currency.** "20 usd in eur", "$20 in yen", or "20 eur" for your own currency. Rates are the European Central Bank's daily ones, from [frankfurter.dev](https://frankfurter.dev). Quickly fetches the whole table the first time you type a conversion, then at most twice a day, so the amounts and currencies you type never leave this Mac.

## Clipboard history

Press **⌃⇧V** in any app, or type `clip` in the launcher. The newest copy is on top, and copying or pasting something again moves it back there.

- Type to search. Every word has to match, and the app a copy came from and its kind count too: "safari", "image", "link invoice".
- **↩** pastes, **⌥↩** pastes without formatting (or a file's path), **space** previews (**⌘Y** once you've typed something), and **⌘⌫** deletes. **⌘K** has these plus **Open Link**, **Show in Finder** and **Don't Save Copies from** an app.
- What you paste stays on the clipboard. Without Accessibility access, Quickly copies it and you press ⌘V.
- Copies are kept for a day, a week or a month (the default), up to 500 of them and 500 MB of images. Change this in **Settings → Clipboard**. Turning the history off deletes it.
- Anything an app marks as private or temporary, the way password managers do, is skipped before its contents are read. Something secret that isn't marked, like a key copied from a web page, is saved like any other text.
- Everything is in `~/Library/Application Support/Quickly/clipboard`, readable only by you, not encrypted, and left out of Time Machine. Files copied in Finder are kept as paths, never as contents.

The rules live in `ClipboardHistory` in QuicklyKit, and `ClipboardStore` does the watching. To try it without touching your real clipboard, add `--pasteboard SomeName` after `--debug-commands`. That build then reads and writes a separate clipboard with that name.

## Editing selected text

Select text in any app and open Quickly. The field says **Search, or edit the selected text**, and typing a change puts **Edit** first. These are one-offs: nothing is sent to Claude and no skill is made.

- The result shows in the launcher with the changed words shaded. **↩** replaces the selection, **⌥↩** copies the result instead, **space** (or **⌘Y**) shows the original, and **esc** goes back. Type another change and press Return to keep going.
- On a web page or other text you can't type in, **↩** copies and **⌥↩** replaces.
- Requests that don't sound like an edit still go where they always did. **Edit** is there as a row, just not the one that's picked.
- Edits with one right answer (uppercase, lowercase, title case, and sorting, reversing or removing duplicates from lines) are done in code, instantly and exactly. Everything else goes to the model, which can miss a mistake or change something you didn't ask about.
- Up to 8,000 characters. A few sentences take about a second, and a full page can take 15 or more.
- A web search keyword on its own, like `g`, offers to search for the selected text.
- Replacing pastes plain text, so bold, links and other formatting inside the selection are lost. If the selection has changed by the time you press Return, Quickly copies the result and leaves the app alone.

Quickly reads the selection through Accessibility each time the launcher opens, in the background, and forgets it on close, unless you gave it to a skill. It's never saved or logged. Password fields are skipped. Some apps, including many built on Chromium, don't share their selection this way, and then nothing is offered. Turn it off in **Settings → Search**.

`TextEdit` in QuicklyKit decides what counts as an edit and holds the model's instructions. After changing them, run `swift run quickly-eval edit` and read the answers.

## Calendar

Type `today`, `tomorrow`, `this week` or `next meeting`. The first time, Quickly asks for Calendar access, and it only reads. Events you declined are left out. From ten minutes before a call until it ends, Return joins it. At other times Return shows the details, and **⌘K** has **Join Meeting**. The same goes for events on Home. Quickly only offers to join links to services it knows, such as Zoom, Meet, Teams, Webex and FaceTime.

## Search

- **Values in the query.** A skill row shows its finished sentence when the query states its values: a number, a length of time ("an hour and a half"), or one of a parameter's choices. Quickly only claims the row when every word is accounted for. Anything vaguer still goes to the on-device router. High-risk skills and skills that read from your screen still open their card.
- **The field answers back.** As you type, Quickly shows what it would add in grey: the rest of an app's name ("saf" shows "ari"), the answer to a sum, or a value a skill is still missing ("sleep my mac" offers "in 10 minutes", or whatever you used last time). → takes it, and ⇥ takes an offered value. Values Quickly has read from your words are shaded. ⇥ steps through them so you can type over one, and ⌥↑ and ⌥↓ change the one the caret is in: a number goes up or down (⇧ for tens) and a choice moves to the next one. A skill that acts after a delay shows the time it will happen.
- **Mentions.** Type `@` to list your skills, and Return or Tab to put one in the field. What you type after it goes to that skill and no other: "@Power action after a delay sleep in 20 minutes". Quickly only reads the values, so it never picks a different skill or builds a new one. ⌘↩ asks Claude to change the mentioned skill instead: "@Tea timer add a chime at the end".
- **Completing a skill.** After you mention a skill, type a few letters or use ↑ and ↓ to browse its choices. Click a row or press Tab or → to fill it in. For example, if a Birchcast panel has reported its shows, pick **Comfort Zone**, then **7 days**. Use ⌥↑ or ⌥↓ to adjust a value. Return submits only what you’ve entered, leaving the grey suggestion out. The usual trust and review rules apply. Suggestions come from the skill and locally saved panel options, so browsing them makes no network requests.
- **Folders and addresses.** Downloads, Documents, Desktop, Applications, Pictures, Movies, Music, iCloud Drive, your home folder and Library open by name. Type or paste an address ("birchtree.me", "localhost:3000", any link starting with https://) and Return opens it in your browser. Without https:// in front, only common endings count, so "notes.md" is still a search.
- **Files.** Other files stay out of the main results. Choose **Search Files** at the bottom of any search, or start with `/` ("/invoice"), to search file and folder names in your home folder. Return opens a file and ⌘↩ shows it in Finder.
- **Aliases.** Press ⌘K on an app or skill and choose **Set Alias**. Typing the alias puts that result first, and values can follow it ("tt 7"). An alias is one word of up to 16 letters or digits.
- **Skill cards.** A pinned skill's card on Home shows a picture of what it asks for: a dial for a length of time, bars for a number with limits, discs for a few choices, a switch, lines for words, a button when there's nothing to ask. While a skill counts down, its dial drains and the card shows the time left.
- **Terminal commands.** Start with `!` to run a command in your own shell, from your home folder: "!git -C ~/Apps/Quickly status". Short results appear in a notification and longer ones in a window. Commands that need you at the keyboard, such as `ssh`, `vim`, `sudo` or `cd`, open in your terminal app instead. Quickly guesses which is which and selects that row; ⌘↩ always opens the terminal. Choose Rex, iTerm or Terminal in **Settings → General**. Commands still running stop when Quickly quits.
- **When nothing matches.** **Settings → Search** holds an ordered list: Spotlight, then web searches for Google, Wikipedia, GitHub and Maps. Reorder them, switch them off, or add your own with `{query}` in the address. A keyword goes straight to one: "g mechanical keyboards". The address can be an app’s own link too: `things:///add?title={query}`.
- **Quicklinks.** An address with no `{query}` is a quicklink: `https://birchtree.me`, `~/Projects` or `things:///show?id=inbox`. It shows up in search by its name, and its keyword is another name for it. `javascript:`, `data:` and `file:` addresses aren’t accepted. Use a path for a file or folder.
- **Things you looked for.** Searches that found nothing, and requests you typed and abandoned, are kept in a list of up to 40 on this Mac. It appears under your skills in the Skills window, with a **Build** button on each. Turn it off in **Settings → Search**.

## Creating a panel

Choose **Skills → New Skill** (⌘N) or type **new skill** in the launcher. A request such as “Make a large blue ten minute timer called Laundry” offers an editable panel alongside Ask Claude. You can also choose **Create a Panel** from the Ask row’s ⌘K menu. For custom interfaces beyond the three starters, use Ask Claude.

- **Timer** counts down whole minutes. Press Start to try the preview. Opening the panel starts the timer.
- **Counter** adds or subtracts a step and resets to zero.
- **Metric** totals daily numbers, oldest first, over the selected number of days. Enter comma-separated values or select a connected API. A shorter series shows how many days were available. Enable the trend for a chart. Save and run a metric to pin its current view to Home.

Use the controls directly, or type or dictate (⌘D) a change and choose **Apply with Claude** (⌘Return). The editor sends the request and draft settings, plus public reference material for the selected connection. Manually entered daily values stay out of the draft sent to Claude. Review the preview and use **Undo edit** before making further changes. The controls and local panels work without Claude.

**Open Once** opens a temporary panel. Closing it leaves no skill, stored panel values or run record. Launcher history follows your existing settings. Press ⌘K on the temporary panel and choose **Save as Skill** to keep a copy. **Save Skill** stores a reusable definition. Leave the input switch on to change minutes, step or days on each run. Use **Edit Panel** in Skills to save a new version. Changes reset trust and require pinning the new version again.

A connected metric accepts one relative GET path like `/stats?days={days}` and an optional dotted field such as `daily.count` for an array of rows. Use daily values or a numeric period total from a path with `{days}`. The preview uses sample data. Open Once asks before each read without remembering permission. A saved skill uses normal connection approvals. Keep secrets out of titles, paths and input values. Entered numbers and API paths are part of saved skills and their exports.

## Following a build

After **Ask Claude**, the launcher stays on the build. Escape or clicking away sends it to the background, and a notification tells you when it's ready.

- **Sketch.** A quick first call guesses the skill's name, inputs, shape and risk within a few seconds. It's labeled as a sketch, and the finished skill may differ.
- **Steps.** The newest steps appear under the field as Claude works. Return opens the full timeline in Activity.
- **One question.** When a request could mean two different skills, Claude may ask once, before writing anything. Pick an option or type your own answer. If you've left the launcher, a notification brings you back to it.
- **Panels take shape.** Activity shows a live preview of a panel that reloads each time its page is saved.
- **A trial run.** A script that only looks at things is run once before you see it, in a sandbox with no network, nowhere to write, and no way to open apps or send them events. The card then quotes what it said. Scripts that wait, take an app as input, or do anything more than look are never tried this way.
- **Allow once.** If Claude asked to read a file or run a command that only reports (`mdls`, `defaults read`, `ls`), the card offers **Allow Once**. Claude does exactly that, updates the skill and brings it back. Anything that runs, writes, deletes or uses the network stays refused, and so do keys, mail, messages and browser data.
- **The thread.** The card lists what you asked for, Claude's question and your answer, each change, and anything you allowed. In Skills, each saved version shows the ask that produced it.

## Speed budget

`make bench` exits with an error when a number crosses its line. The 95th percentile has to stay inside the targets: 50 ms to show the launcher and 16 ms to answer a keystroke in search or the emoji grid. That tail moves with whatever else the Mac is doing, so the median has a tighter line of its own: 30 ms to show, 3.5 ms for search and 2.5 ms for emoji, about twice what this Mac measures. The limits live in `SpeedBudget` in QuicklyKit.

## Usage

Type **usage** or **stats** in the launcher, or choose **Usage…** in the menu bar. Switch between **Month** and **Year** and step back through earlier ones. Each report shows how much Quickly did, how many days you used it, your busiest day, a chart, your top apps, skills and emoji, and a count for everything Quickly tracks.

Quickly keeps one number per day for each thing it counts, plus the names of apps, skills, emoji and System Settings panes. It never keeps what you type, dictate or give to a skill, and skill runs with private inputs aren't counted. Everything is in `~/Library/Application Support/Quickly/usage.json` and nothing is sent anywhere. Turn counting off or clear it in **Settings → General → Usage**.

A development build (`make run`) keeps its own counts in `debug/usage.json`, so testing never touches the real ones. `notifyutil -p me.birchtree.Quickly.debug.usagesample` fills that file with made-up data to look at.

Every feature is counted. To add one, add a case to `Metric` in `QuicklyKit/Sources/QuicklyKit/Usage.swift` and call `Usage.record(.yourMetric)` where the feature does its job. The Usage window picks it up from there, and `make test` fails for a metric nothing records.

## API connections

Type **api** or open **Settings → Connections**. Add a name and HTTPS endpoint, select the authentication method and enter a key if needed. A public documentation link is optional. On the next screen, describe what the API can do and add example uses, one per line. **Suggest from docs** can draft empty fields with Claude when you provide public docs.

**Save API** stores the connection for later and returns to your saved list. Saving makes no network requests and creates no skills or widgets. You can add or change descriptions, examples, docs and launcher topics through **Edit details**.

When you want to do something, ask a question in the launcher using the connection name or one of its topics. You can also choose **Use…** on a saved API to select one or more services. **Ask** returns a copyable answer. **Build Skill** starts a reusable custom interface.

Quickly stores credentials in macOS Keychain. Claude Code uses your request, connection details and any public docs to plan reads, then uses field names and types to select the answer. Quickly fills in the returned values on your Mac. Questions only use GET requests, with route approval. Connected skills also support writes with confirmation for every change.

To follow a build, click **Watch** in Connections or Settings → Skills, type **activity** in the launcher, or choose **Activity** in the menu bar. The newest steps appear first, including file changes, Claude’s messages and validation. Review the finished skill or cancel a build there.

A panel that publishes a summary can be pinned from **⌘K → Pin Widget to Home**. Each set of inputs can have its own widget. You can also use **Settings → Home → Pins → Add Widget** and select the panel. Review the inputs and choose **Open to Pin**. After the panel loads, confirm the widget.

Choose **Edit** in Home → Pins, or select a widget in the launcher and use **⌘K → Edit Widget**. If the skill has changed, clicking the paused widget takes you directly to review. Check the inputs, choose **Open to Update**, approve any necessary reads, then choose **Update Widget**. This keeps the widget’s position across layouts. Cancel to leave it unchanged. Use **Add Widget** for a separate view with different inputs. See the [connected skills guide](docs/connected-skills.md) for examples, supported authentication methods and the PanelKit API.

## Themes

[Instrument Sans](https://github.com/Instrument/instrument-sans) is bundled under the [SIL Open Font License](Quickly/Fonts/InstrumentSans-OFL.txt). It is the default for Quickly, toasts, and generated panels. Panel controls inherit it offline and explicit skill styles take precedence. Code and logs use a monospaced face. [Chakra Petch](https://github.com/m4rc1e/Chakra-Petch) SemiBold, also under the [Open Font License](Quickly/Fonts/ChakraPetch-OFL.txt), sets the small capital labels.

Type or dictate `theme` followed by a description in the launcher, then press Return. You can also open Settings → Themes. A design request sends the description and current draft to Claude Code with tools disabled. Quickly reads a JSON theme and previews both appearances. A follow-up request refines that draft. Only **Apply** saves and activates the result.

Try `theme Silver`, `theme Ice`, `theme Ember`, `theme Phosphor`, `theme Glacier`, `theme Ultraviolet`, `theme Graphite`, `theme Pine`, `theme Ink`, `theme Orbit` or `theme Monochrome` to preview a built-in design offline. Saved names work the same way. **Customize colors and launcher** lets you pick background, text and accent colors separately for light and dark appearances, plus a launcher typeface and corner shape. Quickly adjusts colors for contrast. **Undo** returns to the previous theme. **Reset** returns to Silver and keeps saved themes.

The theme schema and contrast calculations live in QuicklyKit. ThemeStore resolves the selected theme into AppKit and SwiftUI styles and persists the library in user defaults. Themes cannot run scripts or load assets. Emoji, app icons and skill-authored panel content retain their own designs.

## Launcher Home

Press **⌘,** in Quickly or click the sliders next to the microphone to open **Settings → Home**. Choose **Search only** for a bare field or **Show sections** to arrange the space below it. Typing replaces Home with search results. Clear the field to return. Pending reviews and running skills stay accessible in either mode.

- **Pinned** holds apps and saved skills in your chosen order. Select a result and press **⌘P**, right-click it, or use the pin button in Skills. You can also search for pins with **Add** in Home settings. Pinned skills follow the same trust rules as search results.
- **Recent apps** and **Most used** use your local Quickly picks by default. The optional **This Mac** setting counts application launches while Quickly runs, beginning with currently open apps. It stores app identifiers, counts and launch times locally. Switching back to Quickly clears that separate history.
- **Recently added** uses the date an app was added to `/Applications` or `~/Applications`. Replacing an app during an update can change that date. The tools inside Xcode aren't listed here.

Use **Sections → Add section** to choose what to show. Select a section to preview the style and adjust its item count, icon size, spacing, labels, heading and number of columns. The **Cards** layout pairs each skill with a monochrome illustration and shows its global shortcut when assigned. Cards, icon strips, grids, compact lists, buttons, large tiles and widgets share the same keyboard navigation. Widgets add details such as launch counts, file ages or event times.

Pins take priority, then sections fill in order. Each item appears once. Empty sections disappear until they have something to show. Use **Hidden** or right-click an app, skill or file to exclude it across layouts. Hidden items remain searchable. Use arrow keys or Tab to navigate, Return to open, or ⌘1–9 to jump directly to an item.

### Smart sections

- **Running apps** shows open apps in launch order. **Frequent skills** ranks by recorded runs, starting with available Activity history. Runs with private inputs do not count.
- **Recently added** can filter by age. **Modified files** shows files directly inside one folder. Choose a time window and optionally enter extensions like `md, pdf`.
- **Upcoming events** shows events starting within the next 1, 3, 7 or 14 days. Click **Allow Calendar access** in the section editor. Quickly requests the macOS full-access permission needed to read events and makes no calendar edits. Open an item to see details, or to join a call that's about to start.
- **Recent websites** reads a browser history database you explicitly select. Choose Safari’s `History.db`, a Chromium profile’s `History`, or Firefox’s `places.sqlite`. In the picker press ⇧⌘G to enter a folder path. Browser and macOS privacy settings can restrict access. Quickly shows the latest web page per host from recent visits and does not fetch favicons or send history to Claude. Selecting a result opens its URL.

The folder and browser database locations are saved locally. Home reads those sources in the background and keeps results in memory. Remove a section to stop showing it. Items on Home are visible to anyone looking at the screen.

### Layout rules

**New layout** copies the current layout, including pins. Give the copy a name under **Rules**. Combine an active app, a connected display and local hours. For example, choose Safari and 9 AM to 5 PM to use a different layout during the workday. All configured conditions must match. Hours can span midnight. Equal times mean all day.

To pair a layout with a macOS Focus, add Quickly under **System Settings → Focus → Focus Filters** and select a layout. On opening, Quickly prefers that layout, then checks enabled rules from top to bottom, then falls back to Default. A layout without conditions is available through Focus only. Use the layout menu in Home settings to edit any layout. ⌘P changes the layout shown in the launcher. The Skills library’s pin button edits Default.

## Run a trusted skill

Turn on **Trust skill** when you run a skill you’ve reviewed. Next time, select it in search, on Home or in Skills. Quickly uses the choices you specify, then remembered inputs and defaults. A clear request like “turn on dark mode” runs immediately when the inputs are ready.

Press **⌥Return** on a skill result or Option-click **Run** in Skills to review its inputs first. Quickly still asks when it needs more information, the skill requests context, or the saved files have changed. Selecting a high-risk skill directly always opens the card.

### Global shortcuts

In **Skills**, select a skill and click **Record shortcut**. Press a key with Command, Option or Control. Press Escape to cancel recording. Click the current shortcut to replace it, or **×** to clear it. If the combination is taken, Quickly keeps the previous shortcut.

Use the shortcut from any app while Quickly is running in the menu bar. The launcher stays closed. The shortcut uses the same inputs and review rules as **Run** in Skills. Assigning a shortcut does not grant trust. Shortcuts stay on this Mac and are excluded from exported skills. Enable **Settings → General → Open at login** to have them ready after login.

## Customize a skill

Open a saved skill and choose **Customize** in the library or press **⌘L** on its review card. Type a change or press **⇧⌘D** to dictate, then repeat to finish. Try “Add buttons for 5, 10 and 25 minutes and remember the last duration” or “Let me choose several images from Finder and preview their new names.”

**Create Preview** sends the request to Claude Code with a working copy of the saved skill. Open the preview from the notification or the launcher. Try the fields, inspect the source and ask for another change if needed. **Apply Changes** saves a new version without running it. Any change resets trust. Use the version menu under Customize to undo the last change or restore the original. Older versions also appear in the library.

### Inputs from your Mac

Click a source beside a field to fill it for this run. Quickly can read text from the clipboard or the selected text in an app, use Finder selections, and fill in the frontmost app’s bundle ID or the current webpage URL. For text, app and URL context, bring up the launcher over the source app. Selected text needs Accessibility permission and support from the source app. Finder and browser tabs may require Automation permission. Web URLs are supported for Safari, Chrome, Edge, Brave, Arc and Vivaldi.

Quickly never reads these sources just because a skill requests them. Context fields always get a review card. Inputs from the source buttons and file pickers stay out of the customization request and run history. Panel previews pause with private inputs. On Run the skill receives the values, so check its source and network access before sharing sensitive data.

### Native fields for skill authors

Add optional properties to the parameters in `skill.json`. Existing scripts keep the same argument format.

| Property | Behavior |
| --- | --- |
| `control` | Use `slider` on an integer or number with `min` and `max`. For strings use `date` (yyyy-MM-dd), `time` (HH:mm), `color` (#RRGGBB), `multiple` (with `values`) or `files`. |
| `suggestions`, `symbols` | Offer up to eight quick values or swatches. Map enum values to SF Symbol names for icon buttons. |
| `advanced`, `visibleWhen` | Group extra inputs under Advanced options. A rule like `{"field":"mode","equals":"custom"}` depends on an always-visible enum or boolean. Hidden values and defaults are omitted. |
| `remember` | Keep the last number, duration, enum, boolean or color locally for this version. An explicit request takes priority. |
| `context` | Use `finder` on a file, folder or files control, `frontApp` on an app, or `clipboard`, `selection`, `frontApp` or `browserURL` on a plain string. Omit the default. |
| `previewName` | Show proposed filenames using `{stem}`, `{ext}`, `{index}` (starting at 1) and field names such as `{prefix}`. This is a display template. The script implements the actual rename. |

Multiple selections and file lists are JSON arrays encoded as a single string, limited to 100 distinct items and 32 KiB. Parse the argument as JSON to preserve punctuation and spaces in paths.

## On-device speech

Quickly requests microphone access on first use. Settings → Dictation also lets you grant access and download the model ahead of time. [FluidAudio](https://github.com/FluidInference/FluidAudio) caches [Parakeet Ultra for Core ML](https://huggingface.co/FluidInference/parakeet-ultra-coreml) once (about 630 MB). The model is based on NVIDIA’s Parakeet TDT v3, post-trained by Moondream and converted by FluidInference, under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Recording stops after 90 seconds. Audio stays in memory on this Mac. Choosing Ask Claude works the same way as for typed text.

To test without a microphone, run a Debug build with `--debug-commands --speech-fixture` and put a WAV file at `~/Library/Application Support/Quickly/debug/speech.wav`. The debug notifications `me.birchtree.Quickly.debug.holddown` and `me.birchtree.Quickly.debug.holdup` exercise the launcher press and release handlers. The `speechtest` notification sends Command-D to the open launcher.

## Layout

- `Quickly/`: the app. AppKit throughout the launcher, SwiftUI for Settings.
- `QuicklyKit/`: everything testable without UI. Matching, frecency, the app scanner, the calculator, the Claude Code client, the skill format, runner, builder and router.
- `QuicklyKit/Sources/quickly-eval/`: the matching evaluation tool.

Skills live in `~/Library/Application Support/Quickly/Skills/`, one `<id>.quicklyskill` folder each: a `skill.json` manifest and a script (or an `index.html` for a panel). They are plain files, so any editor or git works on them.
- `scripts/shot.sh`: screenshots of a running development build.

Spec and build plan: https://claude.ai/artifact/BDFXaEsdmMrLDQ71PdT1qC (private)

Build log: https://claude.ai/artifact/JDM7CSY5P9gKx75h2SeP4d (private)

## License

Quickly is open source under the [MIT License](LICENSE). The bundled fonts keep their own licenses, linked above.
