#!/usr/bin/env bash
#
# System Monitor release pipeline:
#   archive -> Developer ID export -> notarize -> staple -> verify -> Sparkle-sign
#   -> appcast -> (with --publish) commit, GitHub Release, gh-pages
#
# Usage:
#   ./scripts/release.sh --check              preflight only: is this Mac release-ready?
#   ./scripts/release.sh 0.5.2                test, build and stage locally. Pushes nothing.
#   ./scripts/release.sh 0.5.2 --publish      the same, then ship it.
#
# First-time setup is in distribution/README.md.

set -euo pipefail

cd "$(dirname "$0")/.."

TEAM_ID="4D2U237VRC"
PROFILE="AC_NOTARY"
REPO="delarc0/system-monitor"
APP_NAME="System Monitor.app"

bold() { printf '  \033[1m%s\033[0m\n' "$*"; }
step() { printf '\n\033[1;32m==> %s\033[0m\n' "$*"; }
fail() { printf '\033[1;31mERROR:\033[0m %s\n' "$*" >&2; exit 1; }

PREFLIGHT_OK=1

preflight() {
  step "Preflight"
  [ -f project.yml ] || fail "project.yml not found (this script must live in scripts/ under the repo root)"

  if command -v xcodegen >/dev/null 2>&1; then
    bold "xcodegen: present"
  else
    echo "  xcodegen: MISSING (brew install xcodegen)"; PREFLIGHT_OK=0
  fi

  if xcrun notarytool history --keychain-profile "$PROFILE" >/dev/null 2>&1; then
    bold "notary: keychain profile ${PROFILE} works"
  else
    echo "  notary: MISSING - xcrun notarytool store-credentials ${PROFILE} --apple-id <you> --team-id ${TEAM_ID}"
    PREFLIGHT_OK=0
  fi

  if [ -n "$(git status --porcelain)" ]; then
    echo "  git: working tree DIRTY - commit or stash first, releases must be reproducible"
    PREFLIGHT_OK=0
  else
    bold "git: clean tree at $(git rev-parse --short HEAD)"
  fi

  if gh auth status >/dev/null 2>&1; then
    bold "gh: authenticated"
  else
    echo "  gh: not authenticated (gh auth login)"; PREFLIGHT_OK=0
  fi

  [ "$PREFLIGHT_OK" = 1 ] || fail "preflight failed, fix the items above"
  bold "preflight OK"
}

if [ "$#" = 1 ] && [ "$1" = "--check" ]; then
  preflight
  exit 0
fi

VERSION="${1:-}"
PUBLISH=0
[ "${2:-}" = "--publish" ] && PUBLISH=1
[ "$#" = "$((1 + PUBLISH))" ] || fail "usage: ./scripts/release.sh <version> [--publish]   (or --check)"
[[ "$VERSION" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]] \
  || fail "version must look like 1.2.3, got '$VERSION'"

OLD="$(awk -F'"' '/^[[:space:]]*MARKETING_VERSION:/ {print $2}' project.yml)"
BUILD="$(awk -F'"' '/^[[:space:]]*CURRENT_PROJECT_VERSION:/ {print $2}' project.yml)"
[ -n "$OLD" ] && [[ "$BUILD" =~ ^[0-9]+$ ]] || fail "could not read version and build from project.yml"
[ "$VERSION" != "$OLD" ] && [ "$(printf '%s\n' "$OLD" "$VERSION" | sort -V | tail -1)" = "$VERSION" ] \
  || fail "version must be newer than $OLD"
BUILD=$((BUILD + 1))
if grep -Fq "<sparkle:version>$BUILD</sparkle:version>" distribution/appcast.xml ||
   grep -Fq "<sparkle:shortVersionString>$VERSION</sparkle:shortVersionString>" distribution/appcast.xml; then
  fail "version $VERSION or build $BUILD is already in the appcast"
fi

if [ "$PUBLISH" = 1 ]; then
  [ "$(git rev-parse --abbrev-ref HEAD)" = main ] || fail "--publish must run from main"
  git fetch -q origin main
  git merge-base --is-ancestor FETCH_HEAD HEAD || fail "main is behind origin/main"
  TAG="$(git ls-remote --refs origin "refs/tags/v$VERSION")" || fail "cannot check remote tags"
  [ -z "$TAG" ] || fail "v$VERSION already exists on origin"
  if gh release view "v$VERSION" --repo "$REPO" >/dev/null 2>&1; then
    fail "a GitHub release for v$VERSION already exists"
  fi
fi

preflight
BASE="$(git rev-parse HEAD)"

step "Testing"
LOG="$(mktemp -t system-monitor-release)"
xcodegen generate >/dev/null
xcodebuild -project SystemMonitor.xcodeproj -scheme SystemMonitor \
  CODE_SIGN_IDENTITY="-" CODE_SIGN_STYLE=Automatic test >"$LOG" 2>&1 \
  || { tail -25 "$LOG"; fail "tests failed. Full log: $LOG"; }

# Keep tracked files unchanged through signing so the same version can be retried.
step "Archiving $VERSION (build $BUILD)"
rm -rf build/SystemMonitor.xcarchive build/export
xcodebuild -project SystemMonitor.xcodeproj -scheme SystemMonitor -configuration Release \
  MARKETING_VERSION="$VERSION" CURRENT_PROJECT_VERSION="$BUILD" \
  -clonedSourcePackagesDirPath build/SourcePackages \
  -archivePath build/SystemMonitor.xcarchive -allowProvisioningUpdates archive >"$LOG" 2>&1 \
  || { tail -25 "$LOG"; fail "archive failed. Is this Mac signed in to Xcode (Settings > Accounts)? Full log: $LOG"; }

step "Exporting with Developer ID"
xcodebuild -exportArchive -archivePath build/SystemMonitor.xcarchive \
  -exportPath build/export -exportOptionsPlist distribution/ExportOptions.plist -allowProvisioningUpdates >>"$LOG" 2>&1 \
  || { tail -25 "$LOG"; fail "export failed. Full log: $LOG"; }

APP="build/export/$APP_NAME"
[ -d "$APP" ] || fail "export succeeded but $APP is missing"
[ "$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")" = "$VERSION" ] || fail "wrong exported version"
[ "$(plutil -extract CFBundleVersion raw "$APP/Contents/Info.plist")" = "$BUILD" ] || fail "wrong exported build"
FEED="$(plutil -extract SUFeedURL raw "$APP/Contents/Info.plist")" || fail "exported app has no update feed"

mkdir -p build/releases
ZIP="build/releases/SystemMonitor-$VERSION.zip"

step "Notarizing"
rm -f "$ZIP"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"
SUBMIT="$(xcrun notarytool submit "$ZIP" --keychain-profile "$PROFILE" 2>&1)" \
  || { printf '%s\n' "$SUBMIT"; fail "notarytool submit failed"; }
SUBMISSION="$(printf '%s\n' "$SUBMIT" | awk '/^  id:/ {print $2; exit}')"
[ -n "$SUBMISSION" ] || { printf '%s\n' "$SUBMIT"; fail "no submission id in notarytool output"; }
bold "submitted $SUBMISSION, waiting on Apple"
# `wait` dies on a network blip while the submission keeps processing, so it is retried.
for attempt in $(seq 1 40); do
  xcrun notarytool wait "$SUBMISSION" --keychain-profile "$PROFILE" >>"$LOG" 2>&1 && break
  echo "  wait dropped (attempt $attempt), retrying in 30s"
  sleep 30
done
STATUS="$(xcrun notarytool info "$SUBMISSION" --keychain-profile "$PROFILE" 2>&1 | awk '/status:/ {print $2; exit}')"
if [ "$STATUS" != "Accepted" ]; then
  xcrun notarytool log "$SUBMISSION" --keychain-profile "$PROFILE" || true
  fail "notarization status: ${STATUS:-unknown}"
fi

step "Stapling"
xcrun stapler staple "$APP" >>"$LOG" 2>&1 || { tail -20 "$LOG"; fail "stapling failed"; }

step "Verifying"
codesign --verify --deep --strict "$APP" || fail "code signature does not verify"
spctl -a -vvv "$APP" 2>&1 | grep "source=Notarized Developer ID" >/dev/null \
  || fail "Gatekeeper did not report a notarized Developer ID app"
bold "signature verifies, Gatekeeper accepts it as Notarized Developer ID"

# Re-zip so the archive holds the stapled ticket, and sign that final zip: Sparkle
# checks the signature against the exact bytes it downloads.
step "Sparkle-signing"
rm -f "$ZIP"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"
SIGN_UPDATE="build/SourcePackages/artifacts/sparkle/Sparkle/bin/sign_update"
[ -x "$SIGN_UPDATE" ] || fail "sign_update not found under build/SourcePackages"
ED_LINE="$("$SIGN_UPDATE" --account system-monitor "$ZIP")"
[ -n "$ED_LINE" ] || fail "sign_update returned nothing, is the private key in this Mac's keychain?"

step "Appcast"
URL="https://github.com/${REPO}/releases/download/v${VERSION}/SystemMonitor-${VERSION}.zip"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
ITEM="$STAGE/item.xml"
cat > "$ITEM" <<EOF

        <item>
            <title>Version ${VERSION}</title>
            <sparkle:version>${BUILD}</sparkle:version>
            <sparkle:shortVersionString>${VERSION}</sparkle:shortVersionString>
            <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
            <pubDate>$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')</pubDate>
            <enclosure
                url="${URL}"
                ${ED_LINE}
                type="application/octet-stream" />
        </item>
EOF
sed "/<language>en<\/language>/r ${ITEM}" distribution/appcast.xml > "$STAGE/appcast.xml"
xmllint --noout "$STAGE/appcast.xml" || fail "appcast.xml is not valid XML after insertion"
# sed exits 0 when its anchor is missing, which would publish a feed without this release.
grep "<sparkle:version>${BUILD}</sparkle:version>" "$STAGE/appcast.xml" >/dev/null \
  || fail "appcast.xml has no entry for build ${BUILD}"
sed -E "s/(MARKETING_VERSION: ).*/\1\"$VERSION\"/; s/(CURRENT_PROJECT_VERSION: ).*/\1\"$BUILD\"/" project.yml > "$STAGE/project.yml"
grep -Fq "MARKETING_VERSION: \"$VERSION\"" "$STAGE/project.yml" || fail "version bump did not apply"
grep -Fq "CURRENT_PROJECT_VERSION: \"$BUILD\"" "$STAGE/project.yml" || fail "build bump did not apply"

# Only undo our own writes. Preserve edits made during the build or by a commit hook.
if [ "$(git rev-parse HEAD)" != "$BASE" ] || ! git diff --quiet || ! git diff --cached --quiet; then
  fail "source changed during the release"
fi
cleanup_stage() {
  if [ "$?" -ne 0 ]; then
    for file in project.yml distribution/appcast.xml; do
      if cmp -s "$file" "$STAGE/${file##*/}"; then git restore --worktree -- "$file"; fi
    done
  fi
  rm -rf "$STAGE"
}
trap cleanup_stage EXIT
cp "$STAGE/project.yml" project.yml
cp "$STAGE/appcast.xml" distribution/appcast.xml

if [ "$PUBLISH" != 1 ]; then
  step "Staged only, nothing pushed"
  cat <<EOF
  ${ZIP} is signed, notarized and stapled.
  project.yml and distribution/appcast.xml carry the staging, uncommitted.

  To publish, reset the staging and re-run:
    git checkout -- project.yml distribution/appcast.xml
    ./scripts/release.sh ${VERSION} --publish
EOF
  exit 0
fi

step "Publishing: release commit"
git commit --only -m "Release ${VERSION}" -- project.yml distribution/appcast.xml
trap 'rm -rf "$STAGE"' EXIT
trap 'printf "\033[1;31mPUBLISH INCOMPLETE:\033[0m the release commit exists. Check origin/main, the GitHub Release and gh-pages to see how far it got.\n" >&2' ERR
git push origin HEAD:main

step "Publishing: GitHub Release"
gh release create "v${VERSION}" "$ZIP" --repo "$REPO" --target "$(git rev-parse HEAD)" --title "System Monitor ${VERSION}" \
  --notes "Signed and notarized. Unzip and move to Applications. Existing installs update from the panel."

# The appcast goes last: a feed that names a zip not uploaded yet breaks every update check.
step "Publishing: appcast to gh-pages"
WT="$(mktemp -d "$PWD/build/ghpages-wt.XXXXXX")"
PAGES="$(git ls-remote --heads origin gh-pages)" || fail "cannot check gh-pages"
if [ -n "$PAGES" ]; then
  git fetch origin gh-pages
  git worktree add --detach "$WT" FETCH_HEAD
else
  git worktree add --orphan -b gh-pages "$WT"
fi
cp distribution/appcast.xml "$WT/appcast.xml"
touch "$WT/.nojekyll"
git -C "$WT" add appcast.xml .nojekyll
git -C "$WT" commit -m "appcast: ${VERSION}" >/dev/null
git -C "$WT" push origin HEAD:refs/heads/gh-pages
git worktree remove --force "$WT"
# The first push to gh-pages can enable Pages by itself, so a failed POST may just mean that.
gh api "repos/${REPO}/pages" >/dev/null 2>&1 || \
  gh api "repos/${REPO}/pages" -X POST -f "source[branch]=gh-pages" -f "source[path]=/" >/dev/null 2>&1 || \
  gh api "repos/${REPO}/pages" >/dev/null

# A successful push can leave Pages queued or serving yesterday's feed.
step "Verifying the public update feed"
deadline=$((SECONDS + 600))
until curl -fsSL --max-time 10 "$FEED" | cmp -s distribution/appcast.xml -; do
  if (( SECONDS >= deadline )); then
    fail "v${VERSION} is on GitHub but the signed feed could not be verified at $FEED. Check the Pages deployment before retrying. Do not republish the release."
  fi
  sleep 10
done

step "Done"
cat <<EOF
  System Monitor ${VERSION} (build ${BUILD}) released.
    Release: https://github.com/${REPO}/releases/tag/v${VERSION}
    Appcast: ${FEED}
EOF
