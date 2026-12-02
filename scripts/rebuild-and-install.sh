#!/bin/bash
# Full MTMR rebuild pipeline: commit any pending source changes, push to the
# fork, build locally with Command Line Tools (CI only when assets changed), fix the Sparkle.framework
# symlink/version issue, sign, install, reset TCC permissions, and verify
# it launches cleanly. One command instead of the whole manual sequence.
#
# Usage: scripts/rebuild-and-install.sh "commit message"
# (commit message only needed if there are uncommitted changes to push)
#
# If anything fails after the old app was removed, the previous app is put back.

set -euo pipefail

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"   # the repo this script lives in, wherever it is moved
FORK_REPO="henilptel/MTMR"
APP_PATH="/Applications/MTMR.app"
BUNDLE_ID="Toxblh.MTMR"
WORKFLOW="build-artifact.yml"   # by file name: still found if the display name changes
COMMIT_MSG="${1:-}"

WORK_DIR=$(mktemp -d)
APP_BACKUP=""
INSTALLED=0
cleanup() {
  local rc=$?
  if [ "$rc" -ne 0 ] && [ -n "$APP_BACKUP" ] && [ "$INSTALLED" -eq 0 ]; then
    echo "==> Failed: putting the previous MTMR back..." >&2
    rm -rf "$APP_PATH"
    mv "$APP_BACKUP" "$APP_PATH" && open "$APP_PATH" || true
  fi
  rm -rf "$WORK_DIR"
}
trap cleanup EXIT

cd "$REPO_DIR"

BRANCH=$(git branch --show-current)
if [ "$BRANCH" != "master" ]; then
  echo "ERROR: on branch '$BRANCH'. This script builds master only." >&2
  exit 1
fi

echo "==> Checking for uncommitted changes..."
UNTRACKED=$(git ls-files --others --exclude-standard)
if [ -n "$UNTRACKED" ]; then
  echo "ERROR: untracked files present. Add them with git add, or delete them, then run again:" >&2
  echo "$UNTRACKED" | sed 's/^/    /' >&2
  exit 1
fi
if ! git diff --quiet || ! git diff --cached --quiet; then
  if [ -z "$COMMIT_MSG" ]; then
    echo "ERROR: uncommitted changes present but no commit message given." >&2
    echo "Usage: $0 \"commit message\"" >&2
    exit 1
  fi
  git add -u
  git commit -m "$COMMIT_MSG"
else
  echo "    no uncommitted changes."
fi

echo "==> Pushing to fork..."
git push myfork master
COMMIT_SHA=$(git rev-parse HEAD)
echo "    pushed $COMMIT_SHA"

# Command Line Tools build (no Xcode): x86_64 only, this Mac is Intel. Asset catalog and storyboard need
# actool/ibtool (Xcode), so their compiled output is reused from the installed app.
build_local() {
  local C="$BUILD_DIR/MTMR.app/Contents" OBJ="$WORK_DIR/obj" T=x86_64-apple-macos11.0 f
  mkdir -p "$OBJ" "$C/MacOS" "$C/Resources" "$C/Frameworks"
  for f in MTMR/CBridge/*.m MTMR/CBridge/*.c; do
    clang -c -w -target $T -O2 -fobjc-arc -fmodules -I MTMR/CBridge -F . "$f" -o "$OBJ/$(basename "$f").o"
  done
  swiftc -target $T -swift-version 5 -O -wmo -num-threads 8 -suppress-warnings -module-name MTMR \
    -import-objc-header MTMR/CBridge/TouchBarPrivateApi-Bridging.h -I MTMR/CBridge -F . \
    -Fsystem "$(xcrun --show-sdk-path)/System/Library/PrivateFrameworks" \
    MTMR/*.swift MTMR/Widgets/*.swift "$OBJ"/*.o \
    -framework Sparkle -framework DFRFoundation -framework MultitouchSupport -framework CoreBrightness -framework CoreDisplay \
    -Xlinker -rpath -Xlinker @executable_path/../Frameworks -o "$C/MacOS/MTMR"
  cp MTMR/AppleScripts/*.scpt MTMR/defaultPreset.json MTMR/dsa_pub.pem "$C/Resources/"
  cp -R "$APP_PATH/Contents/Resources/"{Assets.car,AppIcon.icns,Base.lproj} "$C/Resources/"
  cp -R Sparkle.framework "$C/Frameworks/"   # the repo copy has real symlinks: no Sparkle fix needed
  sed -e 's/$(DEVELOPMENT_LANGUAGE)/en/; s/$(EXECUTABLE_NAME)/MTMR/; s/$(PRODUCT_BUNDLE_IDENTIFIER)/Toxblh.MTMR/' \
      -e 's/$(PRODUCT_NAME)/MTMR/; s/$(MACOSX_DEPLOYMENT_TARGET)/11.0/' MTMR/Info.plist > "$C/Info.plist"
  plutil -replace CFBundleIconFile -string AppIcon "$C/Info.plist"
  plutil -replace CFBundleIconName -string AppIcon "$C/Info.plist"
  printf 'APPL????' > "$C/PkgInfo"
}

# CI build: push already done; find (or start) the "Build artifact" run, wait, download the app.
build_ci() {
  find_run() { # event: push or workflow_dispatch; for a dispatch, only runs created after $DISPATCHED_AT
    gh run list --repo "$FORK_REPO" --workflow "$WORKFLOW" --json databaseId,headSha,event,createdAt --limit 10 \
      --jq ".[] | select(.headSha==\"$COMMIT_SHA\" and .event==\"$1\" and .createdAt >= \"${DISPATCHED_AT:-}\") | .databaseId" | head -1
  }

  echo "==> Waiting for '$WORKFLOW' workflow run to appear..."
  RUN_ID=""
  for i in $(seq 1 10); do
    RUN_ID=$(find_run push)
    [ -n "$RUN_ID" ] && break
    sleep 3
  done
  if [ -z "$RUN_ID" ]; then
    # The push changed no path in the workflow's paths filter, so no run started. Start one.
    echo "    no run for this push (no build paths changed). Starting one..."
    DISPATCHED_AT=$(date -u +%Y-%m-%dT%H:%M:%SZ)
    gh workflow run "$WORKFLOW" --repo "$FORK_REPO" --ref master
    for i in $(seq 1 20); do
      RUN_ID=$(find_run workflow_dispatch)
      [ -n "$RUN_ID" ] && break
      sleep 3
    done
  fi
  if [ -z "$RUN_ID" ]; then
    echo "ERROR: could not find the workflow run for this commit." >&2
    exit 1
  fi
  echo "    run id: $RUN_ID"

  echo "==> Waiting for build to complete..."
  gh run watch "$RUN_ID" --repo "$FORK_REPO" --interval 5 > /dev/null || true   # ends on completion, or on a gh error
  CONCLUSION=$(gh run view "$RUN_ID" --repo "$FORK_REPO" --json conclusion --jq '.conclusion')
  if [ "$CONCLUSION" != "success" ]; then
    echo "ERROR: build did not succeed (conclusion: '${CONCLUSION:-unknown}'). See: https://github.com/$FORK_REPO/actions/runs/$RUN_ID" >&2
    exit 1
  fi
  echo "    build succeeded."

  echo "==> Downloading artifact..."
  gh run download "$RUN_ID" --repo "$FORK_REPO" --dir "$BUILD_DIR"
  mv "$BUILD_DIR/MTMR-app" "$BUILD_DIR/MTMR.app"
}

BUILD_DIR="$WORK_DIR/build"
# Local build (about 30 s) unless the asset catalog or storyboard changed since the last CI build: those need Xcode.
# MTMR_CI=1 forces the CI build.
RES_SHA=$(gh run list --repo "$FORK_REPO" --workflow "$WORKFLOW" --status success --limit 1 --json headSha --jq '.[0].headSha' 2>/dev/null || true)
if [ "${MTMR_CI:-0}" != 1 ] && [ -n "$RES_SHA" ] && [ -f "$APP_PATH/Contents/Resources/Assets.car" ] \
   && git diff --quiet "$RES_SHA" HEAD -- MTMR/Assets.xcassets MTMR/Base.lproj 2>/dev/null; then
  echo "==> Building locally..."
  build_local
else
  echo "==> Asset catalog or storyboard changed (or MTMR_CI=1): building on CI..."
  build_ci
fi

echo "==> Quitting running MTMR (by PID, not by name)..."
PATTERN="MTMR.app/Contents/MacOS/MTMR"
PIDS=$(pgrep -f "$PATTERN" || true)
if [ -n "$PIDS" ]; then
  kill $PIDS 2>/dev/null || true
  for i in $(seq 1 20); do
    pgrep -f "$PATTERN" > /dev/null || break
    sleep 0.5
  done
  if pgrep -f "$PATTERN" > /dev/null; then
    echo "    still running after 10s, forcing it to quit..."
    pkill -9 -f "$PATTERN" || true
    sleep 1
  fi
fi
REMAINING=$(pgrep -f "$PATTERN" || true)
if [ -n "$REMAINING" ]; then
  echo "ERROR: MTMR still running (pid(s): $REMAINING)." >&2
  exit 1
fi

# actions/upload-artifact flattens symlinks: Versions/Current and the framework's top-level entries arrive as real
# copies, and codesign rejects that as an "ambiguous bundle format". Put the standard symlinks back.
fix_framework_symlinks() {
  local fw=$1 v e
  [ -d "$fw/Versions" ] || return 0
  v=$(ls "$fw/Versions" | grep -v '^Current$' | head -1)
  [ -n "$v" ] || return 0
  rm -rf "$fw/Versions/Current"
  ln -s "$v" "$fw/Versions/Current"
  for e in "$fw/Versions/$v"/*; do
    [ -e "$e" ] || continue
    [ "$(basename "$e")" = "_CodeSignature" ] && continue
    rm -rf "$fw/$(basename "$e")"
    ln -s "Versions/Current/$(basename "$e")" "$fw/$(basename "$e")"
  done
}

sparkle_version() { /usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$1/Resources/Info.plist" 2>/dev/null || true; }

echo "==> Installing new build (previous app kept as a backup until the launch check passes)..."
if [ -d "$APP_PATH" ]; then
  APP_BACKUP="$WORK_DIR/MTMR.app.previous"
  mv "$APP_PATH" "$APP_BACKUP"
fi
cp -R "$BUILD_DIR/MTMR.app" "$APP_PATH"

# The artifact's Sparkle.framework has its symlinks flattened. Reuse the installed, known-good one, but only
# when it is the same Sparkle version this build was made with; a newer Sparkle in the repo must not be undone.
OLD_SPARKLE="$APP_BACKUP/Contents/Frameworks/Sparkle.framework"
NEW_SPARKLE="$APP_PATH/Contents/Frameworks/Sparkle.framework"
if [ -n "$APP_BACKUP" ] && [ -d "$OLD_SPARKLE" ]; then
  OLD_V=$(sparkle_version "$OLD_SPARKLE"); NEW_V=$(sparkle_version "$NEW_SPARKLE")
  if [ -n "$OLD_V" ] && [ "$OLD_V" = "$NEW_V" ]; then
    echo "    reusing the installed Sparkle.framework ($OLD_V)"
    rm -rf "$NEW_SPARKLE"
    cp -R "$OLD_SPARKLE" "$NEW_SPARKLE"
  else
    echo "    keeping the build's Sparkle.framework (installed: '${OLD_V:-?}', build: '${NEW_V:-?}'), rebuilding its symlinks"
    fix_framework_symlinks "$NEW_SPARKLE"
  fi
else
  fix_framework_symlinks "$NEW_SPARKLE"
fi

echo "==> Signing..."
# A stable self-signed identity keeps MTMR's code requirement the same across builds, so macOS keeps its
# Accessibility grant. Ad-hoc ("-") is the fallback; its requirement is the code hash, new on every build.
SIGN_ID=$(security find-identity -p codesigning 2>/dev/null | awk '/"MTMR Local Signing"/{print $2; exit}')
xattr -cr "$APP_PATH"
if ! codesign --force --deep --sign "${SIGN_ID:--}" "$APP_PATH"; then
  # Last resort: the installed Sparkle signed and ran before, even when it was an older version.
  if [ -n "$APP_BACKUP" ] && [ -d "$OLD_SPARKLE" ]; then
    echo "    signing failed with the build's Sparkle.framework, retrying with the installed one ($OLD_V)..."
    rm -rf "$NEW_SPARKLE"
    cp -R "$OLD_SPARKLE" "$NEW_SPARKLE"
    codesign --force --deep --sign "${SIGN_ID:--}" "$APP_PATH"
  else
    exit 1
  fi
fi

# Auto-fix Sparkle.framework Versions/<letter> mismatch: launch, and if it
# crashes specifically with "Library not loaded ... Sparkle.framework/Versions/X",
# rename our Versions dir to match X and retry once.
#
# TCC reset happens INSIDE this function, immediately before each launch
# attempt (not once at the end) — every new code signature invalidates the
# previous grant, and if a Sparkle-fix re-sign happens between attempts the
# signature changes again. Resetting after launching (the original bug) let
# that first launch's fresh permission prompt/registration get wiped out
# again a few seconds later, so it never showed up in System Settings until
# a manual relaunch (with no reset following it) made it stick.
#
# Returns 0 = running, 1 = failed for another reason, 2 = Sparkle fixed, retry.
attempt_launch_and_fix() {
  if [ -z "$SIGN_ID" ]; then   # an ad-hoc signature changes every build; the stable identity keeps the grant
    tccutil reset AppleEvents "$BUNDLE_ID" > /dev/null 2>&1 || true
    tccutil reset Accessibility "$BUNDLE_ID" > /dev/null 2>&1 || true
  fi
  local marker="$WORK_DIR/launch-marker"
  touch "$marker"   # only crash reports written after this launch count
  open "$APP_PATH"
  sleep 2
  if pgrep -f "$PATTERN" > /dev/null; then
    return 0
  fi
  sleep 1   # give the crash reporter a moment to write the report

  LATEST_CRASH=$(find "$HOME/Library/Logs/DiagnosticReports" -maxdepth 1 -name 'MTMR-*.ips' -newer "$marker" 2>/dev/null | head -1)
  if [ -z "$LATEST_CRASH" ]; then
    return 1
  fi

  NEEDED_LETTER=$(python3 - "$LATEST_CRASH" <<'PY' || true
import json, sys
with open(sys.argv[1]) as f:
    lines = f.read().split('\n', 1)
body = json.loads(lines[1])
for r in body.get('termination', {}).get('reasons', []):
    if 'Sparkle.framework/Versions/' in r:
        print(r.split('Sparkle.framework/Versions/')[1].split('/')[0])
        break
PY
)

  if [ -z "$NEEDED_LETTER" ]; then
    return 1
  fi

  echo "    binary expects Sparkle Versions/$NEEDED_LETTER, fixing..."
  rm -f "$LATEST_CRASH"
  SPARKLE_VERSIONS="$APP_PATH/Contents/Frameworks/Sparkle.framework/Versions"
  CURRENT_LETTER=$(ls "$SPARKLE_VERSIONS" | grep -v Current | head -1)
  if [ "$CURRENT_LETTER" != "$NEEDED_LETTER" ]; then
    mv "$SPARKLE_VERSIONS/$CURRENT_LETTER" "$SPARKLE_VERSIONS/$NEEDED_LETTER"
    rm -f "$SPARKLE_VERSIONS/Current"
    ln -s "$NEEDED_LETTER" "$SPARKLE_VERSIONS/Current"
    codesign --force --deep --sign "${SIGN_ID:--}" "$APP_PATH"
  fi
  return 2
}

echo "==> Launching..."
RC=0
attempt_launch_and_fix || RC=$?
if [ "$RC" -eq 2 ]; then
  echo "==> Retrying launch after Sparkle.framework fix..."
  RC=0
  attempt_launch_and_fix || RC=$?
  if [ "$RC" -ne 0 ]; then
    echo "ERROR: still failing after Sparkle.framework fix attempt. Check crash logs manually." >&2
    exit 1
  fi
elif [ "$RC" -ne 0 ]; then
  echo "ERROR: MTMR failed to launch and no new crash log matched the known Sparkle.framework pattern. Check crash logs manually." >&2
  exit 1
fi
INSTALLED=1

echo "==> Done. MTMR is running:"
pgrep -fl "$PATTERN" || echo "    (it exited after the launch check; check crash logs)"

if [ -z "$SIGN_ID" ]; then
  echo ""
  echo "NOTE: TCC permissions were reset — you may see fresh Automation/Accessibility"
  echo "prompts next time an action that needs them runs. Approve them."
fi
