#!/bin/bash
# Scores the workout planner against your own history. See docs/COACH_REPLAY.md.
# Usage: scripts/coach_replay.sh [--baseline <report.json>]
# Override paths with COACH_REPLAY_DATA and COACH_REPLAY_OUT.
set -euo pipefail

repo="$(cd -P "$(dirname "$0")/.." && pwd -P)"
# From a linked worktree, guard the main checkout too.
main_repo="$(cd -P "$(git -C "$repo" rev-parse --git-common-dir | sed "s|^\([^/]\)|$repo/\1|")/.." && pwd -P)"

home_dir="$HOME/Library/Application Support/LightStackCoachTest"
data="${COACH_REPLAY_DATA:-$home_dir/history.json}"
out="${COACH_REPLAY_OUT:-$home_dir/reports}"
baseline=""

while [ $# -gt 0 ]; do
    case "$1" in
        --baseline)
            [ $# -ge 2 ] || { echo "--baseline needs a file" >&2; exit 2; }
            baseline="$2"; shift 2 ;;
        *) echo "Usage: $0 [--baseline <report.json>]" >&2; exit 2 ;;
    esac
done

absolute() {
    case "$1" in
        /*) printf '%s\n' "$1" ;;
        *) printf '%s\n' "$PWD/$1" ;;
    esac
}

# True when the path, or the nearest folder of it that exists, is the repository or inside it.
in_repo() {
    local p="$1"
    if [ -e "$p" ]; then p="$(realpath "$p")"; fi
    while [ ! -e "$p" ]; do p="$(dirname "$p")"; done
    p="$(realpath "$p")"
    while :; do
        if [ "$p" -ef "$repo" ] || [ "$p" -ef "$main_repo" ]; then return 0; fi
        [ "$p" = "/" ] && return 1
        p="$(dirname "$p")"
    done
}

data="$(absolute "$data")"
out="$(absolute "$out")"
[ -f "$data" ] || { echo "No history file at: $data" >&2; exit 2; }
if [ -n "$baseline" ]; then
    baseline="$(absolute "$baseline")"
    [ -f "$baseline" ] || { echo "No baseline file at: $baseline" >&2; exit 2; }
fi
for path in "$data" "$out" ${baseline:+"$baseline"}; do
    if in_repo "$path"; then
        echo "Refusing: the repository is public and this path is inside it: $path" >&2
        exit 2
    fi
done
mkdir -p "$out"

log="$out/coach-replay-last-run.log"
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
export TEST_RUNNER_COACH_REPLAY_DATA="$data"
export TEST_RUNNER_COACH_REPLAY_OUT="$out"
export TEST_RUNNER_COACH_REPLAY_BASELINE="$baseline"

status=0
xcodebuild test -project "$repo/Lightstack.xcodeproj" -scheme Lightstack \
    -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=latest' \
    -only-testing:LightstackTests/CoachReplayRunTests > "$log" 2>&1 || status=$?

if grep -q "COACH REPLAY BEGIN" "$log"; then
    sed -n '/COACH REPLAY BEGIN/,/COACH REPLAY END/p' "$log" | sed '1d;$d'
elif [ "$status" -eq 0 ]; then
    echo "The replay did not run. Log: $log" >&2
    exit 1
fi
if [ "$status" -ne 0 ]; then
    grep -E "error:|BUILD FAILED|TEST FAILED|^[0-9]+ [a-zA-Z]+: " "$log" | head -30 >&2 || true
    echo "FAILED (exit $status). Log: $log" >&2
fi
exit "$status"
