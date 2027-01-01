#!/bin/zsh
# Ships a new version of Quickly to everyone who runs the release:
#
#   make publish NOTES=notes.md [VERSION=0.2]
#
# 1. Bumps the build number (and the version, if given) in a commit
#    named "<version> build <number>".
# 2. Builds, signs with Developer ID, and notarizes (scripts/notarize.sh).
# 3. Signs the zip with Quickly's Sparkle key and puts it in a GitHub
#    release on this repo with the notes.
# 4. Adds the release to appcast.xml, the feed every copy reads, and
#    pushes it. The push is the moment people see the update.
#
# Quickly 0.1 build 2 reads its feed from mattbirchler/Quickly-releases,
# where releases lived before the code was public. While that repo is
# around and not archived, the release goes into its feed too, so that
# copy updates and switches to the feed here.
#
# NOTES is a short Markdown file written for people: what changed and why
# they'd care. It shows in Sparkle's update window and on the release page.
#
# DRY_RUN=1 does everything except the commits, the upload, and the push,
# and leaves the feed it would publish in build/publish/appcast.xml.
set -euo pipefail
cd "$(dirname "$0")/.."

REPO=mattbirchler/Quickly
FEED=appcast.xml
LEGACY_REPO=mattbirchler/Quickly-releases
LEGACY=build/releases-repo
WORK=build/publish
DRY_RUN=${DRY_RUN:-0}

fail() { echo "$1" >&2; exit 1; }

[[ -n "${NOTES:-}" && -s "$NOTES" ]] || fail "Write release notes for people first, then run: make publish NOTES=path/to/notes.md"
NOTES=$(cd "$(dirname "$NOTES")" && pwd)/$(basename "$NOTES")

if [[ "$DRY_RUN" != 1 ]]; then
    [[ "$(git branch --show-current)" == main ]] || fail "Publish from main."
    [[ -z "$(git status --porcelain)" ]] || fail "Commit or stash your changes first."
    git fetch -q origin main
    [[ "$(git rev-parse HEAD)" == "$(git rev-parse origin/main)" ]] || fail "main isn't in step with origin/main."
fi

scripts/sparkle-tools.sh >/dev/null
vendor/sparkle/bin/generate_keys --account quickly -p >/dev/null 2>&1 \
    || fail "This Mac's keychain has no Sparkle key for Quickly (account \"quickly\"). Updates have to be signed with the key whose public half is in project.yml."

# The old feed, while its repo is still in use.
LEGACY_FEED=""
if [[ "$(gh repo view "$LEGACY_REPO" --json isArchived -q .isArchived 2>/dev/null)" == false ]]; then
    if [[ -d "$LEGACY/.git" ]]; then
        git -C "$LEGACY" checkout -q main
        git -C "$LEGACY" pull -q --ff-only
    else
        rm -rf "$LEGACY"
        gh repo clone "$LEGACY_REPO" "$LEGACY" -- -q
    fi
    [[ -z "$(git -C "$LEGACY" status --porcelain)" ]] || fail "$LEGACY has uncommitted changes."
    [[ -f "$LEGACY/appcast.xml" ]] && LEGACY_FEED="$LEGACY/appcast.xml"
fi

# The next build number is one past both the project and the feed, so
# Sparkle always sees it as newer.
rm -rf "$WORK" && mkdir -p "$WORK"
CURRENT=$(python3 scripts/version.py get)
CURRENT_VERSION=${CURRENT% *}
CURRENT_BUILD=${CURRENT#* }
FEED_BUILD=$(cat "$FEED" $LEGACY_FEED | grep -o '<sparkle:version>[0-9]*</sparkle:version>' | grep -o '[0-9]*' | sort -n | tail -1 || true)
BUILD=$(( (CURRENT_BUILD > ${FEED_BUILD:-0} ? CURRENT_BUILD : ${FEED_BUILD:-0}) + 1 ))
VERSION=${VERSION:-$CURRENT_VERSION}
TAG="v$VERSION-$BUILD"
echo "Publishing Quickly $VERSION build $BUILD"

cp project.yml "$WORK/project.yml.before"
cp "$FEED" "$WORK/appcast.xml.before"
python3 scripts/version.py set "$VERSION" "$BUILD"
# A dry run puts the project and the feeds back the way they were.
restore() {
    if [[ "$DRY_RUN" == 1 ]]; then
        cp "$WORK/project.yml.before" project.yml
        cp "$WORK/appcast.xml.before" "$FEED"
        [[ -n "$LEGACY_FEED" ]] && git -C "$LEGACY" checkout -q -- appcast.xml
    fi
}
trap restore EXIT
if [[ "$DRY_RUN" != 1 ]]; then
    git commit -q -am "$VERSION build $BUILD"
    echo "Committed \"$VERSION build $BUILD\" (not pushed until the release is up)"
fi

ZIP=$(scripts/notarize.sh | tail -1)
[[ -f "$ZIP" ]] || fail "No notarized zip."

# Signature and size for Sparkle, like: sparkle:edSignature="…" length="…"
SIGNATURE=$(vendor/sparkle/bin/sign_update --account quickly "$ZIP")
[[ "$SIGNATURE" == *edSignature* ]] || fail "Couldn't sign the update: $SIGNATURE"
ZIP_URL="https://github.com/$REPO/releases/download/$TAG/$(basename "$ZIP")"

python3 scripts/appcast.py "$FEED" "$VERSION" "$BUILD" "$ZIP_URL" "$SIGNATURE" "$NOTES"
[[ -n "$LEGACY_FEED" ]] && python3 scripts/appcast.py "$LEGACY_FEED" "$VERSION" "$BUILD" "$ZIP_URL" "$SIGNATURE" "$NOTES"

if [[ "$DRY_RUN" == 1 ]]; then
    cp "$FEED" "$WORK/appcast.xml"
    echo "Dry run done. Zip: $ZIP  Feed: $WORK/appcast.xml"
    exit 0
fi

# The zip goes up before either feed points at it, so nothing ever points
# at a missing download. The version commit and its tag are pushed first;
# the feed's change isn't committed yet, so GitHub still has the old one.
# Copies named plain Quickly.dmg and Quickly.zip give every release the
# same download address:
# https://github.com/$REPO/releases/latest/download/Quickly.dmg
DMG="${ZIP%.zip}.dmg"
[[ -f "$DMG" ]] || fail "No disk image next to the zip."
LATEST="$WORK/Quickly.zip"
LATEST_DMG="$WORK/Quickly.dmg"
cp "$ZIP" "$LATEST"
cp "$DMG" "$LATEST_DMG"
git tag "$TAG"
git push -q origin main "$TAG"
gh release create "$TAG" "$DMG" "$LATEST_DMG" "$ZIP" "$LATEST" --repo "$REPO" --title "Quickly $VERSION (build $BUILD)" --notes-file "$NOTES"
git commit -q -m "release: $VERSION build $BUILD" -- "$FEED"
git push -q origin main
if [[ -n "$LEGACY_FEED" ]]; then
    git -C "$LEGACY" commit -q -am "release: $VERSION build $BUILD"
    git -C "$LEGACY" push -q origin main
fi
echo "Published Quickly $VERSION build $BUILD. Macs pick it up within a day, or right away with Check for Updates."
