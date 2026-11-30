#!/bin/bash
# The family's phones, from any worktree: install this branch's build, pull a phone's data, launch the app, collect
# device logs, and keep the kids' phones on main by themselves. Phones are named by the first word of their row in
# CLAUDE.local.md's device table ("dan", …), with `parent`, `kids` and `all` for groups; the table lives only in the
# main checkout (git-ignored).
#
#   Tools/phones.sh status                         which phones answer, and the build each last got from here
#   Tools/phones.sh install [phones] [--launch] [--wait <min>] [--no-build]
#   Tools/phones.sh pull <phone> [group|mirror|app] [dest]
#   Tools/phones.sh launch <phone> [-- <app arguments>]
#   Tools/phones.sh logs <phone> [minutes]         sudo log collect (needs a cable and the password: run it in a terminal)
#   Tools/phones.sh hold <phones> | release <phones>   keep autoupdate off a phone, or give it back
#   Tools/phones.sh autoupdate install [phones] | uninstall | status | run [--dry-run] [phones]
#
# install refuses a branch that doesn't contain origin/main (a stale build silently undoes main's work on a phone),
# builds once, installs on every phone at once, retrying a phone that's asleep or off Wi-Fi for --wait minutes
# (default 3), and prints one line per phone. Only one install runs at a time across worktrees. It doesn't launch the
# app unless asked: a launch on a kid's phone takes over the screen. Exit status: 0 when every phone got the build.
#
# autoupdate: a launchd job (every 10 minutes) that brings the kids' phones (or the phones named at install) to main,
# the way the App Store updates an app: it builds each new commit of main once, in its own checkout ($CHECKOUT), after
# ThymeKit's tests pass, and installs it on a phone that's behind when devicectl sees it on the network. It never
# launches the app. A phone whose last install came from a branch is left alone while that branch is being tested:
# until the branch is in main, its PR closes or the branch is gone (or `release`); a phone with a build the install
# log doesn't know (Xcode's Run) is left alone too. It notifies at each install, and once a day about a phone held or
# unseen for 3 days. Its log: $AUTO/autoupdate.log.
set -uo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
COMMON=$(cd "$ROOT" && cd "$(git rev-parse --git-common-dir)" && pwd)
MAIN=$(dirname "$COMMON")
TABLE="$MAIN/CLAUDE.local.md"
REPO=danfoygel/screenthyme
BUNDLE=com.danfoygel.screenthyme
SRC=$ROOT   # the checkout install builds and installs from: autoupdate's own for its installs
HISTORY=${PHONES_HISTORY:-$COMMON/phones-installs.log}
LOCK="$COMMON/phones.lock"
AUTO=${PHONES_AUTO_DIR:-$COMMON/autoupdate}
CHECKOUT=${PHONES_AUTO_CHECKOUT:-$HOME/Library/Developer/ScreenThyme-autoupdate}
AGENT=com.danfoygel.screenthyme.autoupdate
PLIST="$HOME/Library/LaunchAgents/$AGENT.plist"
DAYS=3      # held or unseen this long: a daily reminder
DRY=0

die() { echo "phones: $*" >&2; exit 2; }
app() { echo "$SRC/build/Build/Products/Debug-iphoneos/ScreenThyme.app"; }
plist_get() { /usr/libexec/PlistBuddy -c "Print :$2" "$1/Info.plist" 2>/dev/null; }
cap() { echo "$(echo "${1:0:1}" | tr '[:lower:]' '[:upper:]')${1:1}"; }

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

# The phones lock, held until this script exits; taking it again is a no-op. `lock try` gives up at once (status 1)
# when another install holds it.
LOCKED=0
lock() {
    [ $LOCKED -eq 1 ] && return 0
    local waited=0
    until mkdir "$LOCK" 2>/dev/null; do
        local holder; holder=$(cat "$LOCK/pid" 2>/dev/null)
        if [ -n "$holder" ] && ! kill -0 "$holder" 2>/dev/null; then rm -rf "$LOCK"; continue; fi
        [ "${1:-}" = try ] && return 1
        [ $waited -eq 0 ] && echo "Waiting for another install ($(cat "$LOCK/what" 2>/dev/null))…"
        sleep 5; waited=$((waited + 5))
        [ $waited -ge 900 ] && die "another install has held the phones for 15 minutes ($LOCK)"
    done
    echo $$ >"$LOCK/pid"; echo "$(basename "$SRC") at $(date +%H:%M)" >"$LOCK/what"
    LOCKED=1
    trap 'rm -rf "$LOCK"' EXIT
}

# Builds $SRC for devices. CFBundleVersion is HEAD's commit count (Xcode's own builds stay "1"): the install log
# records it, so autoupdate can tell from `devicectl device info apps` when a phone has a build it didn't log.
build_app() {
    cd "$SRC" || return 1
    echo "Building $(git rev-parse --abbrev-ref HEAD) at $(git rev-parse --short HEAD)…"
    xcodegen generate --quiet || { echo "phones: xcodegen failed" >&2; return 1; }
    local log; log=$(mktemp)
    if ! xcodebuild -project ScreenThyme.xcodeproj -scheme ScreenThyme -destination 'generic/platform=iOS' \
        -derivedDataPath build -allowProvisioningUpdates CURRENT_PROJECT_VERSION="$(git rev-list --count HEAD)" \
        build >"$log" 2>&1; then
        grep -E 'error:' "$log" | sort -u | head -20; rm -f "$log"; echo "phones: build failed" >&2; return 1
    fi
    rm -f "$log"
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
    cd "$SRC" || exit 2
    git fetch -q origin main 2>/dev/null || echo "phones: couldn't fetch origin/main; checking against the last fetch"
    if ! git merge-base --is-ancestor origin/main HEAD; then
        die "this branch is $(git rev-list --count HEAD..origin/main) commits behind origin/main: merge main first"
    fi
    if [ $build -eq 1 ]; then build_app || exit 2; fi
    local app; app=$(app)
    [ -d "$app" ] || die "no device build at $app"
    # The commit the build stamped (project.yml's "Stamp the build"): with --no-build, build/ may predate HEAD.
    local stamped version branch
    stamped=$(plist_get "$app" STCommit); version=$(plist_get "$app" CFBundleVersion)
    branch=${PHONES_BRANCH:-$(git rev-parse --abbrev-ref HEAD)}
    if [ "${stamped%-dirty}" != "$(git rev-parse --short HEAD)" ]; then
        die "build/ holds ${stamped:-an unstamped build}, not HEAD ($(git rev-parse --short HEAD)): run without --no-build"
    fi
    lock
    local deadline=$(($(date +%s) + wait * 60)) dir; dir=$(mktemp -d)
    echo "Installing on $(echo "$targets" | awk '{print $1}' | xargs)…"
    while read -r name udid; do
        (
            if attempt "$deadline" "$dir/$name" device install app --device "$udid" "$app"; then
                echo "$(date '+%F %T') $name $branch $stamped $version" >>"$HISTORY"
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
        local last; last=$(last_install "$name" | cut -d' ' -f1,2,4,5)
        printf '  %-8s %-7s %-45s last install: %s\n' "$name" "$role" "$state" "${last:-none from here}"
    done
}

# --- autoupdate --------------------------------------------------------------------------------------------------

# A phone's last line in the install log: "date time name branch commit [version]".
last_install() { grep -E "^[0-9-]+ [0-9:]+ $1 " "$HISTORY" 2>/dev/null | tail -1; }
event() { mkdir -p "$AUTO"; echo "$(date '+%F %T') $*" >>"$AUTO/autoupdate.log"; }
notify() {
    [ $DRY -eq 1 ] && return
    event "$1"
    osascript -e "display notification \"$1\" with title \"ScreenThyme phones\"" >/dev/null 2>&1 || true
}
# notify once per key (a key with today's date in it: once a day).
notify_once() {
    [ $DRY -eq 1 ] && return
    grep -qxF "$1" "$AUTO/notified" 2>/dev/null && return
    echo "$1" >>"$AUTO/notified"; notify "$2"
    tail -200 "$AUTO/notified" >"$AUTO/notified.tmp" && mv "$AUTO/notified.tmp" "$AUTO/notified"
}

# The UDIDs devicectl sees now (on this Mac's network or a cable), one per line.
visible() {
    local out; out=$(mktemp)
    xcrun devicectl list devices --json-output "$out" >/dev/null 2>&1 || { rm -f "$out"; return 1; }
    python3 -I -c '
import json, sys
for d in json.load(open(sys.argv[1]))["result"]["devices"]:
    if d.get("connectionProperties", {}).get("tunnelState") in ("connected", "disconnected"):
        print(d.get("hardwareProperties", {}).get("udid", ""))' "$out"
    rm -f "$out"
}

# The CFBundleVersion of the app on a phone, or "none"; fails when the phone doesn't answer.
installed_version() {
    local out; out=$(mktemp)
    if ! xcrun devicectl device info apps --device "$1" --bundle-id "$BUNDLE" --timeout 60 --json-output "$out" \
        >/dev/null 2>&1; then rm -f "$out"; return 1; fi
    python3 -I -c '
import json, sys
apps = json.load(open(sys.argv[1]))["result"]["apps"]
print(apps[0].get("bundleVersion", "?") if apps else "none")' "$out"
    rm -f "$out"
}

# What autoupdate should do with a phone, given main's commit: sets V_STATE (current, update or held), V_WHY and
# V_SINCE (when the phone's hold began, in seconds since epoch).
verdict() {
    local name=$1 target=$2 line date time branch commit
    V_SINCE=0
    if [ -f "$AUTO/hold-$name" ]; then
        V_STATE=held V_WHY="on hold since $(cat "$AUTO/hold-$name") (release $name)"
        V_SINCE=$(stat -f %m "$AUTO/hold-$name"); return
    fi
    line=$(last_install "$name")
    if [ -z "$line" ]; then V_STATE=update V_WHY="no install from here on record"; return; fi
    read -r date time _ branch commit _ <<<"$line"
    commit=${commit%-dirty}
    if git merge-base --is-ancestor "$target" "$commit" 2>/dev/null; then
        V_STATE=current V_WHY="has $commit ($branch)"; return
    fi
    if [ "$(cat "$AUTO/release-$name" 2>/dev/null)" = "$line" ]; then
        V_STATE=update V_WHY="released from $branch"; return
    fi
    V_STATE=update
    case "$branch" in
        main) V_WHY="has main at $commit"; return ;;
        HEAD) V_STATE=held V_WHY="a detached build ($commit) since $date (release $name)" ;;
        *)
            # A branch build: held while that branch is being tested.
            if git merge-base --is-ancestor "$commit" "$target" 2>/dev/null; then
                V_WHY="$branch ($commit) is in main"; return
            fi
            local pr
            pr=$(gh pr list --repo "$REPO" --head "$branch" --state all --json state,number \
                --jq 'if length > 0 then "\(.[0].state) #\(.[0].number)" else "" end' 2>/dev/null) || pr=unknown
            case "$pr" in
                MERGED*) V_WHY="$branch's PR ${pr#* } merged"; return ;;
                CLOSED*) V_WHY="$branch's PR ${pr#* } closed"; return ;;
                OPEN*) V_STATE=held V_WHY="testing $branch (PR ${pr#* }) since $date" ;;
                unknown) V_STATE=held V_WHY="testing $branch since $date (couldn't ask GitHub about its PR)" ;;
                *)
                    if git show-ref -q --verify "refs/heads/$branch" \
                        || git ls-remote --exit-code -q origin "refs/heads/$branch" >/dev/null 2>&1; then
                        V_STATE=held V_WHY="testing $branch since $date"
                    else V_WHY="$branch is gone"; return; fi ;;
            esac ;;
    esac
    V_SINCE=$(date -j -f '%F %T' "$date $time" +%s 2>/dev/null || echo 0)
}

hold() {
    [ $# -gt 0 ] || die "usage: hold <phones>"
    local targets; targets=$(pick "$@") || exit 2
    mkdir -p "$AUTO"
    while read -r name _; do
        date '+%F %T' >"$AUTO/hold-$name"; rm -f "$AUTO/release-$name"
        echo "$name: held: autoupdate leaves it alone until \`Tools/phones.sh release $name\`"
    done <<<"$targets"
}

release() {
    [ $# -gt 0 ] || die "usage: release <phones>"
    local targets; targets=$(pick "$@") || exit 2
    mkdir -p "$AUTO"
    while read -r name _; do
        rm -f "$AUTO/hold-$name"; last_install "$name" >"$AUTO/release-$name"
        echo "$name: released: autoupdate brings it to main when it next sees it"
    done <<<"$targets"
}

# One autoupdate pass (launchd's job, every 10 minutes). --dry-run only says what it would do.
autoupdate_run() {
    local fresh=0 only=()
    while [ $# -gt 0 ]; do
        case "$1" in
            --dry-run) DRY=1 ;;
            --fresh) fresh=1 ;;
            *) only+=("$1") ;;
        esac
        shift
    done
    mkdir -p "$AUTO"
    cd "$ROOT" || exit 2   # verdict's git commands; launchd starts in /
    [ $DRY -eq 1 ] || [ -e "$CHECKOUT/.git" ] || die "no checkout at $CHECKOUT: run \`autoupdate install\`"
    if [ $fresh -eq 0 ]; then
        git -C "$ROOT" fetch -q origin main 2>/dev/null || { echo "couldn't fetch origin/main: next time"; return 0; }
        if [ $DRY -eq 0 ]; then
            git -C "$CHECKOUT" reset -q --hard origin/main && git -C "$CHECKOUT" clean -qfd \
                || die "couldn't bring $CHECKOUT to origin/main"
            # Run as main's version of this script from here on.
            [ "$ROOT" = "$CHECKOUT" ] && exec /bin/bash "$CHECKOUT/Tools/phones.sh" autoupdate run --fresh \
                "${only[@]+"${only[@]}"}"
        fi
    fi
    SRC=$CHECKOUT
    local target short names seen now
    target=$(git -C "$ROOT" rev-parse origin/main); short=$(git -C "$ROOT" rev-parse --short origin/main)
    # The phones named, or those `autoupdate install` was given (a list of names, one per line).
    [ ${#only[@]} -gt 0 ] || read -ra only <<<"$(xargs <"$AUTO/phones" 2>/dev/null || echo kids)"
    names=$(pick "${only[@]}") || exit 2
    seen=$(visible) || seen=""
    now=$(date +%s)
    echo "main is at $short"

    local due=() behind=0 name udid here last
    while read -r name udid <&3; do
        here=0
        if grep -qx "$udid" <<<"$seen"; then here=1; [ $DRY -eq 0 ] && echo "$now" >"$AUTO/seen-$name"; fi
        [ -f "$AUTO/seen-$name" ] || [ $DRY -eq 1 ] || echo "$now" >"$AUTO/seen-$name"   # counts from the first run
        verdict "$name" "$target"
        printf '  %-8s %-8s %s%s\n' "$name" "$V_STATE" "$V_WHY" "$([ $here -eq 1 ] && echo ' · on the network')"
        case "$V_STATE" in
            update)
                behind=1
                if [ $here -eq 1 ]; then due+=("$name")
                else
                    last=$(cat "$AUTO/seen-$name" 2>/dev/null || echo "$now")
                    [ $((now - last)) -ge $((DAYS * 86400)) ] && notify_once "unseen $name $(date +%F)" \
                        "$(cap "$name")'s phone hasn't been on the network for $(((now - last) / 86400)) days, and it's behind main"
                fi ;;
            held)
                [ "$V_SINCE" -gt 0 ] && [ $((now - V_SINCE)) -ge $((DAYS * 86400)) ] && notify_once \
                    "held $name $(date +%F)" "$(cap "$name")'s phone: $V_WHY. Main has moved on: Tools/phones.sh release $name gives it back" ;;
        esac
    done 3<<<"$names"
    [ $DRY -eq 0 ] && [ $behind -eq 1 ] || return 0

    # Build each commit of main once, ahead of the phones turning up, and only pass on one whose tests pass.
    [ -f "$AUTO/failed-$short" ] && { echo "main at $short failed to build or test: waiting for the next commit"; return 0; }
    if [ "$(plist_get "$(app)" STCommit)" != "$short" ]; then
        event "building main at $short"
        renice -n 10 -p $$ >/dev/null 2>&1   # a build in the background, while the Mac is in use
        if ! { (cd "$SRC/ThymeKit" && swift test) && (build_app); } >"$AUTO/build.log" 2>&1; then
            touch "$AUTO/failed-$short"
            notify_once "failed $short" "main at $short didn't build or pass ThymeKit's tests, so no phone gets it ($AUTO/build.log)"
            return 0
        fi
        event "built main at $short (build $(plist_get "$(app)" CFBundleVersion))"
    fi
    [ ${#due[@]} -gt 0 ] || return 0

    lock try || { echo "another install holds the phones: next time"; return 0; }
    # Again under the lock: an install from a worktree may have just landed.
    local go=() version logged
    for name in "${due[@]}"; do
        verdict "$name" "$target"
        [ "$V_STATE" = update ] || continue
        udid=$(pick "$name" | awk '{print $2}')
        version=$(installed_version "$udid") || { echo "  $name: didn't say which build it has: next time"; continue; }
        if [ "$version" = none ]; then
            notify_once "missing $name" "ScreenThyme isn't on $(cap "$name")'s phone; autoupdate doesn't reinstall it"; continue
        fi
        logged=$(last_install "$name" | awk '{print $6}')
        if [ -n "$logged" ] && [ "$version" != "$logged" ] && [ "${V_WHY#released}" = "$V_WHY" ]; then
            notify_once "unlogged $name $version" "$(cap "$name")'s phone has a build the install log doesn't know (build $version, from Xcode?), so autoupdate leaves it. Tools/phones.sh release $name to update it"
            continue
        fi
        go+=("$name")
    done
    [ ${#go[@]} -gt 0 ] || return 0
    local out
    out=$(PHONES_BRANCH=main install "${go[@]}" --no-build --wait 3)
    echo "$out"
    local result
    for name in "${go[@]}"; do
        result=$(grep -E "^  $name " <<<"$out" | sed -E 's/^ +[a-z]+ +//')
        case "$result" in
            installed*) rm -f "$AUTO/release-$name"; notify "$(cap "$name")'s phone has main at $short" ;;
            *) event "$name: ${result:-no result}" ;;
        esac
    done
}

autoupdate_install() {
    local names=("$@"); [ ${#names[@]} -gt 0 ] || names=(kids)
    pick "${names[@]}" >/dev/null || exit 2
    mkdir -p "$AUTO"; printf '%s\n' "${names[@]}" >"$AUTO/phones"
    git -C "$MAIN" fetch -q origin main || die "couldn't fetch origin/main"
    git -C "$MAIN" show origin/main:Tools/phones.sh | grep -q '^autoupdate_run()' \
        || die "main's Tools/phones.sh has no autoupdate yet: merge it first (launchd runs main's copy)"
    if [ ! -e "$CHECKOUT/.git" ]; then
        git -C "$MAIN" worktree prune
        git -C "$MAIN" worktree add -q --detach "$CHECKOUT" origin/main || die "couldn't make $CHECKOUT"
    fi
    mkdir -p "$(dirname "$PLIST")"
    cat >"$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>$AGENT</string>
    <key>ProgramArguments</key>
    <array><string>/bin/bash</string><string>$CHECKOUT/Tools/phones.sh</string><string>autoupdate</string><string>run</string></array>
    <key>StartInterval</key><integer>600</integer>
    <key>RunAtLoad</key><true/>
    <key>EnvironmentVariables</key>
    <dict><key>PATH</key><string>$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin</string></dict>
    <key>StandardOutPath</key><string>/dev/null</string>
    <key>StandardErrorPath</key><string>$AUTO/launchd.log</string>
</dict>
</plist>
EOF
    launchctl bootout "gui/$(id -u)/$AGENT" 2>/dev/null
    launchctl bootstrap "gui/$(id -u)" "$PLIST" || die "launchctl couldn't load $PLIST"
    echo "autoupdate: every 10 minutes for ${names[*]}, building main in $CHECKOUT"
    echo "log: $AUTO/autoupdate.log · Tools/phones.sh autoupdate status"
}

autoupdate_uninstall() {
    launchctl bootout "gui/$(id -u)/$AGENT" 2>/dev/null
    rm -f "$PLIST"
    [ -e "$CHECKOUT/.git" ] && git -C "$MAIN" worktree remove --force "$CHECKOUT"
    echo "autoupdate: off (holds, the log and the install history are kept in $AUTO)"
}

autoupdate_status() {
    if launchctl print "gui/$(id -u)/$AGENT" >/dev/null 2>&1
    then echo "autoupdate: on, for $(xargs <"$AUTO/phones" 2>/dev/null)"
    else echo "autoupdate: off (Tools/phones.sh autoupdate install)"; fi
    autoupdate_run --dry-run
    if [ -s "$AUTO/autoupdate.log" ]; then echo "Last events:"; tail -8 "$AUTO/autoupdate.log" | sed 's/^/  /'; fi
    if [ -s "$AUTO/launchd.log" ]; then echo "Errors (launchd.log):"; tail -5 "$AUTO/launchd.log" | sed 's/^/  /'; fi
}

autoupdate() {
    local sub=${1:-}; shift || true
    case "$sub" in
        install|uninstall|status|run) "autoupdate_$sub" "$@" ;;
        *) die "autoupdate install [phones] | uninstall | status | run [--dry-run] [phones]" ;;
    esac
}

command=${1:-}; shift || true
case "$command" in
    install|pull|launch|logs|status|hold|release|autoupdate) "$command" "$@"; exit ;;
    *) sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
