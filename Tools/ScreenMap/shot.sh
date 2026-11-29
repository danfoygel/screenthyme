#!/bin/sh
# One screenshot of one screen in the Simulator, to look at a change without tapping by hand or running the whole
# tour: ScreenTour's testOpen taps <path> from a fresh launch, in the test kid's replayed day (test mode, test data only).
#
#   Tools/ScreenMap/shot.sh "<path>" [out.jpg] [simulator]
#
# <path> is the taps, separated by "/": tab names and button labels, e.g. "Kids/Leo/Day timeline" or
# "Settings/You/Test mode". It starts where the app opens: the parent's tabs, unless an earlier full tour left the app
# in the kid role. The first run on a Simulator also runs the tour's setup (about a minute more); later runs reuse it.
# The simulator defaults to "iPhone 18 Pro", newest runtime.
set -e
usage='usage: shot.sh "<path>" [out.jpg] [simulator]'
PATH_TAPS=${1:?$usage}
OUT=${2:-${TMPDIR:-/tmp}/screenthyme-shot.jpg}
DEVICE=${3:-iPhone 18 Pro}
SITE=$(mktemp -d)
export TEST_RUNNER_SCREEN_TOUR_PATH="$PATH_TAPS"
"$(dirname "$0")/capture.sh" "$DEVICE" "$SITE" --reuse testOpen
mv "$SITE/shots/open.jpg" "$OUT" && rm -rf "$SITE" && echo "$OUT"
