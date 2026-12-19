# Quickly

A keyboard-first Mac launcher that opens apps and runs errands. Quickly is a working name.

Press a global hotkey, type a few letters, and switch to an app. Anything that isn't an app becomes a reusable, reviewable skill built with Claude Code.

Status: Phase 0 (Claude Code spike) and Phase 1 (launcher core) are built. Apps, System Settings panes, math and unit conversion work. The Claude-built skills come next.

## Build and run

Needs Xcode 27 and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

    make run       # development build, with a timing line in the panel
    make install   # optimized build copied to /Applications
    make test      # QuicklyKit's unit tests
    make bench     # opens the launcher 30 times, types 450 queries, prints timings

Option-Space opens the launcher. Change it under Settings in the menu bar item.

To sign with your own team, put `DEVELOPMENT_TEAM` and `QUICKLY_BUNDLE_PREFIX` in `Config/Local.xcconfig`.

## Layout

- `Quickly/`: the app. AppKit throughout the launcher, SwiftUI for Settings.
- `QuicklyKit/`: everything testable without UI. Matching, frecency, the app scanner, the calculator, the Claude Code client.
- `scripts/shot.sh`: screenshots of a running development build.

Spec and build plan: https://claude.ai/artifact/BDFXaEsdmMrLDQ71PdT1qC (private)

Build log: https://claude.ai/artifact/JDM7CSY5P9gKx75h2SeP4d (private)
