# Quickly

A keyboard-first Mac launcher. See docs/guide.md for what it does and docs/development.md for how it's built and laid out. README.md is the public front page: it's for people deciding whether to download it, so keep developer notes out of it.

- `make build` builds the app, `make test` runs QuicklyKit's unit tests, `make bench` checks the speed budget.
- `make run` and `make bench` quit any running Quickly first, including the installed one. To try a build beside it, use `open -n build/Build/Products/Debug/Quickly.app --args --debug-commands`.

## Every feature records usage

A new feature isn't finished until it's counted. This applies to anything a person can do with Quickly: a new result type, command, window, shortcut or skill behavior.

1. Add a case to `Metric` in `QuicklyKit/Sources/QuicklyKit/Usage.swift`, with its `group` and `title`. Give it a `topTitle` only if a list of names is worth showing.
2. Call `Usage.record(.yourMetric)` (or `Usage.record(.yourMetric, item: name)`) in the app at the point where the feature does its job, not where it's offered.
3. Run `make test`. `UsageTests` fails when a metric is declared and never recorded.

The Usage window lists every `Metric` on its own, so there's no UI work.

Rules for what gets recorded:

- Counts only, plus names Quickly already shows (an app, a skill, an emoji). Never typed or dictated text, file paths, URLs, terminal commands or a skill's inputs.
- Skill runs with private inputs aren't recorded, the same as the run count.
- Recording happens on the launcher's hot path. Keep it to the one `Usage.record` call.
- A `Metric` raw value is the key on disk. Don't rename one.
- If a change extends an existing feature and an existing metric already covers it, reuse that metric and say so.
