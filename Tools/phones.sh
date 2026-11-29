#!/bin/bash
# The family's phones, from any worktree: install this branch's build, pull a phone's data, launch the app, collect
# device logs. Phones are named by the first word of their row in CLAUDE.local.md's device table ("dan", …), with
# `parent`, `kids` and `all` for groups; the table lives only in the main checkout (git-ignored).
#
#   Tools/phones.sh status                         which phones answer, and the build each last got from here
#   Tools/phones.sh install [phones] [--launch] [--wait <min>] [--no-build]
#   Tools/phones.sh pull <phone> [group|mirror|app] [dest]
#   Tools/phones.sh launch <phone> [-- <app arguments>]
#   Tools/phones.sh logs <phone> [minutes]         sudo log collect (needs a cable and the password: run it in a terminal)
#
# install refuses a branch that doesn't contain origin/main (a stale build silently undoes main's work on a phone),
# builds once, installs on every phone at once, retrying a phone that's asleep or off Wi-Fi for --wait minutes
# (default 3), and prints one line per phone. Only one install runs at a time across worktrees. It doesn't launch the
# app unless asked: a launch on a kid's phone takes over the screen. Exit status: 0 when every phone got the build.
set -uo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
COMMON=$(cd "$ROOT" && cd "$(git rev-parse --git-common-dir)" && pwd)
MAIN=$(dirname "$COMMON")
TABLE="$MAIN/CLAUDE.local.md"
BUNDLE=com.danfoygel.screenthyme
APP="$ROOT/build/Build/Products/Debug-iphoneos/ScreenThyme.app"
HISTORY="$COMMON/phones-installs.log"
LOCK="$COMMON/phones.lock"

die() { echo "phones: $*" >&2; exit 2; }

# "name role udid" for each phone in CLAUDE.local.md's table.
phones() {
    [ -f "$TABLE" ] || die "no device table: $TABLE"
    sed -nE "s/^\| *([A-Za-z]+)'s [^|]*\| *\`([0-9A-F-]{20,})\` *\|.*/\1 \2 &/p" "$TABLE" | while read -r name udid line; do
        case "$line" in *"(parent"*) role=parent ;; *) role=kid ;; esac
        echo "$(echo "$name" | tr '[:upper:]' '[:lower:]') $role $udid"
    done
}

# The phones a list of names and groups means, one "name udid" per line.
pick() {
    local all; all=$(phones)
    [ $# -eq 0 ] && set -- all
    for want in "$@"; do
        case "$want" in
            all) echo "$all" ;;
            parent|parents) echo "$all" | awk '$2 == "parent"' ;;
            kid|kids) echo "$all" | awk '$2 == "kid"' ;;
            *) echo "$all" | awk -v n="$(echo "$want" | tr '[:upper:]' '[:lower:]')" '$1 == n' | grep . \
                || die "no phone \"$want\" (have: $(echo "$all" | awk '{print $1}' | xargs))" ;;
        esac
    done | awk '!seen[$1]++ {print $1, $3}'
}

# Why a devicectl run failed, in a few words, from its output.
reason() {
    if grep -qiE 'locked|10003' "$1"; then echo "locked: unlock it"
    elif grep -qiE '4016|unavailable|not (be )?found|no device|timed out|timeout' "$1"; then echo "not answering: wake it, same Wi-Fi, or a cable"
    elif grep -qiE 'reset by peer|interrupted|NWError|disk image|tunnel' "$1"; then echo "connection dropped"
    else grep -iE 'error|failed' "$1" | head -1 | cut -c1-120
    fi
}

# Runs devicectl "$@" for one phone until it works or `deadline` (seconds since epoch) passes. Output in $out.
attempt() {
    local deadline=$1 out=$2; shift 2
    local pause=5
    while :; do
        xcrun devicectl "$@" --timeout 120 >"$out" 2>&1 && return 0
        [ "$(date +%s)" -ge "$deadline" ] && return 1
        sleep "$pause"; [ $pause -lt 30 ] && pause=$((pause * 2))
    done
}

lock() {
    local waited=0
    until mkdir "$LOCK" 2>/dev/null; do
        local holder; holder=$(cat "$LOCK/pid" 2>/dev/null)
        if [ -n "$holder" ] && ! kill -0 "$holder" 2>/dev/null; then rm -rf "$LOCK"; continue; fi
        [ $waited -eq 0 ] && echo "Waiting for another install ($(cat "$LOCK/what" 2>/dev/null))…"
        sleep 5; waited=$((waited + 5))
        [ $waited -ge 900 ] && die "another install has held the phones for 15 minutes ($LOCK)"
    done
    echo $$ >"$LOCK/pid"; echo "$(basename "$ROOT") at $(date +%H:%M)" >"$LOCK/what"
    trap 'rm -rf "$LOCK"' EXIT
}

install() {
    local wait=3 launch=0 build=1 names=()
    while [ $# -gt 0 ]; do
        case "$1" in
            --wait) wait=${2:?}; shift ;;
            --launch) launch=1 ;;
            --no-build) build=0 ;;
            *) names+=("$1") ;;
        esac
        shift
    done
    local targets; targets=$(pick "${names[@]+"${names[@]}"}") || exit 2
    cd "$ROOT" || exit 2
    git fetch -q origin main 2>/dev/null || echo "phones: couldn't fetch origin/main; checking against the last fetch"
    if ! git merge-base --is-ancestor origin/main HEAD; then
        die "this branch is $(git rev-list --count HEAD..origin/main) commits behind origin/main: merge main first"
    fi
    if [ $build -eq 1 ]; then
        echo "Building $(git rev-parse --abbrev-ref HEAD) at $(git rev-parse --short HEAD)…"
        xcodegen generate --quiet || die "xcodegen failed"
        local log; log=$(mktemp)
        if ! xcodebuild -project ScreenThyme.xcodeproj -scheme ScreenThyme -destination 'generic/platform=iOS' \
            -derivedDataPath build -allowProvisioningUpdates build >"$log" 2>&1; then
            grep -E 'error:' "$log" | sort -u | head -20; rm -f "$log"; die "build failed"
        fi
        rm -f "$log"
    fi
    [ -d "$APP" ] || die "no device build at $APP"
    # The commit the build stamped (project.yml's "Stamp the build"): with --no-build, build/ may predate HEAD.
    local stamped; stamped=$(/usr/libexec/PlistBuddy -c 'Print :STCommit' "$APP/Info.plist" 2>/dev/null)
    if [ "${stamped%-dirty}" != "$(git rev-parse --short HEAD)" ]; then
        die "build/ holds ${stamped:-an unstamped build}, not HEAD ($(git rev-parse --short HEAD)): run without --no-build"
    fi
    lock
    local deadline=$(($(date +%s) + wait * 60)) dir; dir=$(mktemp -d)
    echo "Installing on $(echo "$targets" | awk '{print $1}' | xargs)…"
    while read -r name udid; do
        (
            if attempt "$deadline" "$dir/$name" device install app --device "$udid" "$APP"; then
                echo "$(date '+%F %T') $name $(git rev-parse --abbrev-ref HEAD) $stamped" >>"$HISTORY"
                if [ $launch -eq 1 ]; then
                    if attempt "$deadline" "$dir/$name" device process launch --device "$udid" --terminate-existing "$BUNDLE"
                    then echo installed, launched; else echo "installed, not launched: $(reason "$dir/$name")"; fi
                else echo installed; fi
            else echo "NOT installed: $(reason "$dir/$name")"; fi >"$dir/$name.result"
        ) &
    done <<<"$targets"
    wait
    local failed=0
    while read -r name _; do
        printf '  %-8s %s\n' "$name" "$(cat "$dir/$name.result")"
        grep -q '^NOT' "$dir/$name.result" && failed=1
    done <<<"$targets"
    rm -rf "$dir"
    return $failed
}

pull() {
    local name=${1:?usage: pull <phone> [group|mirror|app] [dest]} what=${2:-group}
    local udid; udid=$(pick "$name" | awk '{print $2}') || exit 2
    local tmp=${TMPDIR:-/tmp}; local dest=${3:-${tmp%/}/screenthyme-phones/$name-$what}
    local args
    case "$what" in
        group) args=(--domain-type appGroupDataContainer --domain-identifier group.com.danfoygel.screenthyme --source Library/ScreenThyme) ;;
        mirror) args=(--domain-type appDataContainer --domain-identifier $BUNDLE --source "Library/Application Support/FamilyData") ;;
        app) args=(--domain-type appDataContainer --domain-identifier $BUNDLE --source "Library/Application Support") ;;
        *) die "pull what? group, mirror or app" ;;
    esac
    rm -rf "$dest"; mkdir -p "$dest"
    local out; out=$(mktemp)
    if attempt $(($(date +%s) + 120)) "$out" device copy from --device "$udid" "${args[@]}" --destination "$dest"; then
        rm -f "$out"; echo "$dest"
    else
        echo "phones: pull from $name failed: $(reason "$out")" >&2; rm -f "$out"; exit 1
    fi
}

launch() {
    local name=${1:?usage: launch <phone> [-- args]}; shift
    [ "${1:-}" = "--" ] && shift
    local udid; udid=$(pick "$name" | awk '{print $2}') || exit 2
    local out; out=$(mktemp)
    if attempt $(($(date +%s) + 60)) "$out" device process launch --device "$udid" --terminate-existing "$BUNDLE" "$@"
    then echo "launched on $name"; rm -f "$out"
    else echo "phones: launch on $name failed: $(reason "$out")" >&2; rm -f "$out"; exit 1; fi
}

logs() {
    local name=${1:?usage: logs <phone> [minutes]} minutes=${2:-30}
    local udid; udid=$(pick "$name" | awk '{print $2}') || exit 2
    local out="$MAIN/$name.logarchive"
    rm -rf "$out"
    echo "Collecting $minutes minutes of $name's logs (needs a cable, the phone unlocked, and your password)…"
    sudo log collect --device-udid "$udid" --last "${minutes}m" --output "$out" && echo "$out (private: delete it after use)"
}

status() {
    phones | while read -r name role udid; do
        local out; out=$(mktemp)
        if xcrun devicectl device info details --device "$udid" --timeout 20 >"$out" 2>&1
        then state=answering; else state=$(reason "$out"); fi
        rm -f "$out"
        local last; last=$(grep " $name " "$HISTORY" 2>/dev/null | tail -1 | cut -d' ' -f1,2,4,5)
        printf '  %-8s %-7s %-45s last install: %s\n' "$name" "$role" "$state" "${last:-none from here}"
    done
}

command=${1:-}; shift || true
case "$command" in
    install|pull|launch|logs|status) "$command" "$@" ;;
    *) sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
