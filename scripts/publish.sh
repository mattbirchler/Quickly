#!/bin/zsh
# Ships a new version of Quickly to everyone who runs the release:
#
#   make publish NOTES=notes.md [VERSION=0.2]
#
# 1. Bumps the build number (and the version, if given) in a commit
#    named "<version> build <number>".
# 2. Builds, signs with Developer ID, and notarizes (scripts/notarize.sh).
# 3. Signs the zip with Quickly's Sparkle key and puts it in a GitHub
#    release on mattbirchler/Quickly-releases (public) with the notes.
#    This repo, the code, is private.
# 4. Adds the release to appcast.xml in Quickly-releases and pushes it.
#    The push is the moment people see the update.
#
# NOTES is a short Markdown file written for people: what changed and why
# they'd care. It shows in Sparkle's update window and on the release page.
#
# DRY_RUN=1 does everything except the commits, the upload, and the push,
# and leaves the feed it would publish in build/publish/appcast.xml.
set -euo pipefail
cd "$(dirname "$0")/.."

REPO=mattbirchler/Quickly-releases
RELEASES=build/releases-repo
FEED=$RELEASES/appcast.xml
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

if [[ -d "$RELEASES/.git" ]]; then
    git -C "$RELEASES" checkout -q main
    git -C "$RELEASES" pull -q --ff-only
elif gh repo view "$REPO" >/dev/null 2>&1; then
    gh repo clone "$REPO" "$RELEASES" -- -q
elif [[ "$DRY_RUN" == 1 ]]; then
    # No releases repo yet: a dry run shows the feed it would start.
    mkdir -p "$RELEASES" && git -C "$RELEASES" init -q -b main
else
    fail "There's no $REPO yet. Create it, public, with: gh repo create $REPO --public --description \"Downloads and updates for Quickly\""
fi
[[ -z "$(git -C "$RELEASES" status --porcelain)" ]] || fail "$RELEASES has uncommitted changes."
# The first release starts the feed.
NEW_FEED=0
[[ -f "$FEED" ]] || { cp scripts/appcast-template.xml "$FEED"; NEW_FEED=1; }

# The next build number is one past both the project and the live feed, so
# Sparkle always sees it as newer.
rm -rf "$WORK" && mkdir -p "$WORK"
CURRENT=$(python3 scripts/version.py get)
CURRENT_VERSION=${CURRENT% *}
CURRENT_BUILD=${CURRENT#* }
FEED_BUILD=$(grep -o '<sparkle:version>[0-9]*</sparkle:version>' "$FEED" | grep -o '[0-9]*' | sort -n | tail -1 || true)
BUILD=$(( (CURRENT_BUILD > ${FEED_BUILD:-0} ? CURRENT_BUILD : ${FEED_BUILD:-0}) + 1 ))
VERSION=${VERSION:-$CURRENT_VERSION}
TAG="v$VERSION-$BUILD"
echo "Publishing Quickly $VERSION build $BUILD"

cp project.yml "$WORK/project.yml.before"
python3 scripts/version.py set "$VERSION" "$BUILD"
# A dry run puts the project and the feed back the way they were.
restore() {
    if [[ "$DRY_RUN" == 1 ]]; then
        cp "$WORK/project.yml.before" project.yml
        if [[ "$NEW_FEED" == 1 ]]; then rm -f "$FEED"; else git -C "$RELEASES" checkout -q -- appcast.xml; fi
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

if [[ "$DRY_RUN" == 1 ]]; then
    cp "$FEED" "$WORK/appcast.xml"
    echo "Dry run done. Zip: $ZIP  Feed: $WORK/appcast.xml"
    exit 0
fi

# The zip goes up before the feed points at it, so nothing ever points at
# a missing download. A copy named plain Quickly.zip gives every release
# the same download address:
# https://github.com/$REPO/releases/latest/download/Quickly.zip
LATEST="$WORK/Quickly.zip"
cp "$ZIP" "$LATEST"
git tag "$TAG"
git push -q origin main "$TAG"
git -C "$RELEASES" add appcast.xml
git -C "$RELEASES" commit -q -m "release: $VERSION build $BUILD"
# A brand new repo needs its branch on GitHub before a release can be made in it.
[[ "$NEW_FEED" == 1 ]] && git -C "$RELEASES" push -q -u origin main
gh release create "$TAG" "$ZIP" "$LATEST" --repo "$REPO" --title "Quickly $VERSION (build $BUILD)" --notes-file "$NOTES"
[[ "$NEW_FEED" == 1 ]] || git -C "$RELEASES" push -q origin main
echo "Published Quickly $VERSION build $BUILD. Macs pick it up within a day, or right away with Check for Updates."
