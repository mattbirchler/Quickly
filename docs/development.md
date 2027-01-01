# Working on Quickly

How to build, test and release it, and where things live. What it does is in the [README](../README.md) and the [guide](guide.md).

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

## Speed budget

`make bench` exits with an error when a number crosses its line. The 95th percentile has to stay inside the targets: 50 ms to show the launcher and 16 ms to answer a keystroke in search or the emoji grid. That tail moves with whatever else the Mac is doing, so the median has a tighter line of its own: 30 ms to show, 3.5 ms for search and 2.5 ms for emoji, about twice what this Mac measures. The limits live in `SpeedBudget` in QuicklyKit.

## Layout

- `Quickly/`: the app. AppKit throughout the launcher, SwiftUI for Settings.
- `QuicklyKit/`: everything testable without UI. Matching, frecency, the app scanner, the calculator, the Claude Code client, the skill format, runner, builder and router.
- `QuicklyKit/Sources/quickly-eval/`: the matching evaluation tool.
- `scripts/shot.sh`: screenshots of a running development build.

Skills live in `~/Library/Application Support/Quickly/Skills/`, one `<id>.quicklyskill` folder each: a `skill.json` manifest and a script (or an `index.html` for a panel). They are plain files, so any editor or git works on them.

## Adding a feature

- Add it to the What It Does page in `GuideSettings.swift` and to [the guide](guide.md).
- Count it: add a case to `Metric` and call `Usage.record`. `make test` fails for a metric nothing records.
