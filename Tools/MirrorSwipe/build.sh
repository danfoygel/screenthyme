#!/bin/sh
# Builds MirrorSwipe into ~/Applications/MirrorSwipe.app and signs it with this Mac's Apple Development certificate.
# The same certificate on every build keeps its Accessibility grant; the first build needs one (System Settings ›
# Privacy & Security › Accessibility, after `mirror-swipe check` asks).
#
#   Tools/MirrorSwipe/build.sh
set -eu
here=$(cd "$(dirname "$0")" && pwd)
app="$HOME/Applications/MirrorSwipe.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$here/Info.plist" "$app/Contents/Info.plist"
cp "$here/mirror-swipe" "$app/Contents/Resources/mirror-swipe"
rm -f "$app/Contents/Resources/main.swift"    # the source lives here now
swiftc -O "$here/main.swift" -o "$app/Contents/MacOS/MirrorSwipe"
codesign -f -s "Apple Development" "$app"
echo "built $app"
out=$(mktemp)
open -W -g --stdout "$out" -a "$app" --args status 2>/dev/null && cat "$out"
rm -f "$out"
