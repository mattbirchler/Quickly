# Quickly

A keyboard-first Mac launcher that opens apps and runs errands. Quickly is a working name.

Press a global hotkey, type a few letters, and switch to an app. Anything that isn't an app becomes a reusable, reviewable skill built with Claude Code.

What works today:

- **Launcher.** Apps, System Settings panes, math, unit conversion, and files by name. Option-Space opens it.
- **Dictation.** Hold Space after pressing Option-Space, speak, then release Space. If you change your launcher shortcut, hold that shortcut instead. For hands-free dictation, click the microphone or press Command-D in Quickly, then repeat to finish. Escape cancels. A preview appears as you speak. The final text replaces the selection in one edit and waits for you to pick a result.
- **Appearance.** Settings → General follows the system by default. Monochrome is the default theme. Type `theme` to customize Quickly or preview a new design with `theme warm paper with serif type`.
- **Emoji picker.** Control-Command-Space, or type `:` in the launcher. Picks paste into the app in front.
- **Skills.** Type a request ("turn off my computer in 10 minutes") and choose Ask Claude. Claude Code writes a small script in a locked-down session that can't run anything. You read it on a review card, then run it. Next time, the same kind of request reuses the skill with new values.
- **Panel skills.** Requests that want something on screen ("a 4-minute tea timer with big green numbers") become a small floating panel drawn with HTML, in a sandbox with no network and no file access.
- **Skills window.** Browse, run, edit in your own editor, duplicate, export and import skills, and see every build and run.

Quickly only ever launches the `claude` command you installed and signed in to. It never reads your sign-in, and nothing Claude writes runs until you have seen it.

## Build and run

Needs Xcode 27 and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

    make run       # development build, with a timing line in the panel
    make install   # optimized build copied to /Applications
    make test      # QuicklyKit's unit tests
    make bench     # opens the launcher 40 times, types 450 queries, prints timings

To measure how well requests are matched to skills (104 test requests):

    cd QuicklyKit && swift run quickly-eval apple          # Apple's on-device model
    cd QuicklyKit && swift run quickly-eval claude haiku   # Claude, through the claude command

Option-Space opens the launcher. Change it under Settings in the menu bar item.

To sign with your own team, put `DEVELOPMENT_TEAM` and `QUICKLY_BUNDLE_PREFIX` in `Config/Local.xcconfig`.

## Themes

Type or dictate `theme` followed by a description in the launcher, then press Return. You can also open Settings → Themes. A design request sends the description and current draft to Claude Code with tools disabled. Quickly reads a JSON theme and previews both appearances. A follow-up request refines that draft. Only **Apply** saves and activates the result.

Try `theme Pine`, `theme Ink`, `theme Orbit` or `theme Monochrome` to preview a built-in design offline. Saved names work the same way. **Customize colors and launcher** lets you pick background, text and accent colors separately for light and dark appearances, plus a launcher typeface and corner shape. Quickly adjusts colors for contrast. **Undo** returns to the previous theme. **Reset** returns to Monochrome and keeps saved themes.

The theme schema and contrast calculations live in QuicklyKit. ThemeStore resolves the selected theme into AppKit and SwiftUI styles and persists the library in user defaults. Themes cannot run scripts or load assets. Emoji, app icons and skill-authored panel content retain their own designs.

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
