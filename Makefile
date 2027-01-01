PROJECT = Quickly.xcodeproj
SCHEME = Quickly
DERIVED = build
XCODEBUILD = xcodebuild -project $(PROJECT) -scheme $(SCHEME) -derivedDataPath $(DERIVED) CLANG_COVERAGE_MAPPING=NO ENABLE_CODE_COVERAGE=NO

.PHONY: generate build test release bench run install notarize publish clean

generate:
	xcodegen generate --quiet

# Output is filtered to errors, warnings in app code, and the result line.
# The exit status is xcodebuild's.
build: generate
	@mkdir -p $(DERIVED)
	@$(XCODEBUILD) -configuration Debug build > $(DERIVED)/last-build.log 2>&1; status=$$?; \
	grep -E "error:|warning:.*Quickly/(Quickly|QuicklyKit)/|BUILD (SUCCEEDED|FAILED)" $(DERIVED)/last-build.log | sort -u; \
	exit $$status

# QuicklyKit's unit tests. No UI, no network, no real claude calls.
test:
	cd QuicklyKit && swift test 2>&1 | grep -E "error|warning: unre|✘|failed|passed|Test run" | tail -30

run: build
	@pkill -x Quickly && sleep 0.5 || true
	open $(DERIVED)/Build/Products/Debug/Quickly.app --args --debug-commands

# An optimized build with the benchmark hooks on, for measuring.
release: generate
	@mkdir -p $(DERIVED)
	@$(XCODEBUILD) -configuration Release build > $(DERIVED)/last-release.log 2>&1; status=$$?; \
	grep -E "error:|BUILD (SUCCEEDED|FAILED)" $(DERIVED)/last-release.log | sort -u; \
	exit $$status

bench: release
	@pkill -x Quickly && sleep 0.5 || true
	@open $(DERIVED)/Build/Products/Release/Quickly.app --args --debug-commands
	@sleep 3
	@notifyutil -p me.birchtree.Quickly.debug.bench
	@sleep 18
	@pkill -x Quickly || true
	@cat "$$HOME/Library/Application Support/Quickly/debug/bench.txt"
	@grep -q "^BUDGET OK" "$$HOME/Library/Application Support/Quickly/debug/bench.txt" || { echo "make bench: over the speed budget (see QuicklyKit SpeedBudget)"; exit 1; }

# Release build copied into /Applications. This is the one to live on.
install: generate
	@mkdir -p $(DERIVED)
	@$(XCODEBUILD) -configuration Release build > $(DERIVED)/last-release.log 2>&1; status=$$?; \
	grep -E "error:|BUILD (SUCCEEDED|FAILED)" $(DERIVED)/last-release.log | sort -u; \
	exit $$status
	@pkill -x Quickly || true
	@rm -rf /Applications/Quickly.app
	cp -R $(DERIVED)/Build/Products/Release/Quickly.app /Applications/Quickly.app
	@echo "Installed /Applications/Quickly.app"

# A Release build signed with Developer ID and notarized by Apple, zipped
# in build/notarized/ so it opens on any Mac. Needs fastlane/.env.
notarize:
	@scripts/notarize.sh

# Ship a new version to everyone through Sparkle. Needs release notes:
#   make publish NOTES=notes.md [VERSION=0.2]
# DRY_RUN=1 builds and notarizes but uploads nothing.
publish:
	@NOTES="$(NOTES)" VERSION="$(VERSION)" DRY_RUN="$(DRY_RUN)" scripts/publish.sh

clean:
	rm -rf $(DERIVED) QuicklyKit/.build
