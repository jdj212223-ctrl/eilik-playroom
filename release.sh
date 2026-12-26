#!/bin/zsh
# Tests and publishes the committed version as a GitHub release.
# Usage: ./release.sh "What changed"      (bump the version in build.sh and commit first)
set -e
cd "${0:A:h}"
[ -n "$1" ] || { echo "Say what changed: ./release.sh \"notes\""; exit 1; }
[ -z "$(git status --porcelain)" ] || { echo "Commit your changes first."; exit 1; }
[ "$(git branch --show-current)" = main ] || { echo "Switch to main first."; exit 1; }
V=$(sed -n 's|.*CFBundleShortVersionString</key><string>\([^<]*\)<.*|\1|p' build.sh)
[ -n "$V" ] || { echo "No version found in build.sh."; exit 1; }
if gh release view "v$V" >/dev/null 2>&1; then echo "v$V is already released. Bump the version in build.sh."; exit 1; fi

# Build from a clean copy, so the release holds exactly what is committed.
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
git clone -q . "$WORK/src"
"$WORK/src/build.sh"
APP="$WORK/src/Eilik Playroom.app"
BIN="$APP/Contents/MacOS/EilikPlayroom"
codesign --verify --strict "$APP"

# This one checks motor timing, so nothing else runs beside it.
python3 -B test/fake_eilik.py "$BIN" || { echo "Tests failed. Nothing was released."; exit 1; }
node test/tune_test.js & E=$!
node test/games_test.js & I=$!
python3 -B test/agents_test.py "$BIN" & F=$!
"$WORK/src/minecraft-mod/build.sh" & G=$!
python3 -B test/watch_test.py "$BIN" & H=$!
python3 -B test/teach_test.py "$BIN" & J=$!
OK=1; for p in $E $F $G $H $I $J; do wait $p || OK=0; done
[ $OK = 1 ] || { echo "Tests failed. Nothing was released."; exit 1; }

mkdir -p "$WORK/src/minecraft-player/build/gametest"
(cd "$WORK/src/minecraft-player" && ./gradlew build runGametest --console=plain) > "$WORK/player.log" 2>&1 || { tail -30 "$WORK/player.log"; echo "Tests failed. Nothing was released."; exit 1; }

ZIP="$WORK/Eilik-Playroom-$V.zip"
ditto -c -k --keepParent "$APP" "$ZIP"
printf '%s\n\n%s\n' "$1" "**Opening it:** you need an Apple silicon Mac with macOS 14 or later. Unzip, then open the app. It isn't signed with a paid Apple developer account, so macOS will block it the first time. To allow it, go to System Settings > Privacy & Security and choose Open Anyway.

This is an unofficial fan project, not made or supported by Energize Lab." > "$WORK/notes.md"
git push -q origin main
gh release create "v$V" "$ZIP" "$WORK"/src/minecraft-mod/build/*.jar "$WORK"/src/minecraft-player/build/libs/eilik-player-fabric-1.20.1-1.7.2.jar --target "$(git rev-parse HEAD)" --title "Eilik Playroom $V" --notes-file "$WORK/notes.md"
