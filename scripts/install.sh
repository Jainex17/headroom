#!/bin/sh
# Builds the app, puts it in /Applications and starts it.
set -e
cd "$(dirname "$0")/.."
./scripts/build.sh
target=/Applications/Headroom.app
if [ -d "$target" ] && [ "$(defaults read "$target/Contents/Info" CFBundleIdentifier)" != app.headroom.mac ]; then
  echo "Another app named Headroom is in /Applications. Stopping." >&2
  exit 1
fi
pkill -f "^$target/Contents/MacOS/Headroom" || true
# macOS refuses to open the new copy while the old one is still quitting.
tries=0
while pgrep -f "^$target/Contents/MacOS/Headroom" > /dev/null; do
  tries=$((tries + 1))
  if [ "$tries" -gt 50 ]; then echo "The old Headroom does not quit. Stopping." >&2; exit 1; fi
  sleep 0.1
done
rm -rf "$target"
# macOS keeps the files compressed and reads them as usual. That halves the space.
ditto --hfsCompression dist/Headroom.app "$target"
open "$target" || { sleep 1; open "$target"; }
echo "Installed $target"
