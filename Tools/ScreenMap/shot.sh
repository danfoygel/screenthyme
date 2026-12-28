#!/bin/sh
# One screenshot of one screen in the Simulator, to look at a change without tapping by hand or running the whole
# tour: ScreenTour's testOpen taps <path> from a fresh launch, in the test kid's replayed day (test mode, test data only).
#
#   Tools/ScreenMap/shot.sh "<path>" [out.jpg] [simulator] ["<launch args>"]
#
# <path> is the taps, separated by "/": tab names and button labels, e.g. "Kids/Leo/Day timeline" or
# "Settings/You/Test mode"; "scroll" pages down (a first step of Alerts, Places or Settings opens the menu). It starts where the app
# opens: the parent's Kids screen, unless an earlier full tour left the app in the kid role. The first run on a Simulator also runs the tour's setup (about a minute more); later runs reuse it.
# The simulator defaults to "iPhone 18 Pro", newest runtime.
# <launch args> are words added to the app's launch arguments, for sample data the replayed day doesn't have, for the
# test kid (AppModel.handleSampleDataArguments): "-addTestGrants Leo" (requests for more time and every kind of answer),
# "-addTestCategories Leo" (Apple's category items), "-addTestPolicyChanges Leo" (Change history), "-addTestProhibited
# Leo" (a Default policy prohibiting Games; with -addTestCategories), "-addTestOverride Leo" (two favorite policies,
# one applied for 2 hours), "-addTestGoals Leo" (a goal on the first limit, two weeks judged), or several together.
set -e
usage='usage: shot.sh "<path>" [out.jpg] [simulator] ["<launch args>"]'
PATH_TAPS=${1:?$usage}
OUT=${2:-${TMPDIR:-/tmp}/screenthyme-shot.jpg}
DEVICE=${3:-iPhone 18 Pro}
SITE=$(mktemp -d)
export TEST_RUNNER_SCREEN_TOUR_PATH="$PATH_TAPS"
export TEST_RUNNER_SCREEN_TOUR_ARGS="${4:-}"
"$(dirname "$0")/capture.sh" "$DEVICE" "$SITE" --reuse testOpen
mv "$SITE/shots/open.jpg" "$OUT" && rm -rf "$SITE" && echo "$OUT"
