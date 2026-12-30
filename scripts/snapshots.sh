#!/usr/bin/env bash
# Paints every look of the made-up day into PNG files, in English and Russian. Needs no permission and shows no window.
#   scripts/snapshots.sh [folder]     everything, into dist/snapshots by default
#   scripts/snapshots.sh --readme     only the pictures of the README, into docs/screenshots
# SCALE=1 makes smaller pictures (2 by default). Two at a time and each for a minute at most: a picture takes memory.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCALE="${SCALE:-2}"
README=false
OUT="$ROOT/dist/snapshots"
case "${1:-}" in
    --readme) README=true; OUT="$ROOT/docs/screenshots" ;;
    -*) echo "Usage: scripts/snapshots.sh [--readme | folder]" >&2; exit 64 ;;
    ?*) mkdir -p "$1"; OUT="$(cd "$1" && pwd)" ;;
esac

swift build -c release --package-path "$ROOT" --product Ithildin
APP="$(swift build -c release --package-path "$ROOT" --show-bin-path)/Ithildin"
# Settings of its own, that is none: the pictures do not depend on those of the person who makes them.
ITHILDIN_HOME="$(mktemp -d)"
JOBS="$(mktemp)"
trap 'rm -rf "$ITHILDIN_HOME" "$JOBS"' EXIT
export APP OUT ITHILDIN_HOME

# One picture: its name, then the options.
add() { printf '%s\n' "$*" >> "$JOBS"; }

STATES="idle work ask done err soon last begun offer rec call also stop trans ready sync synced flag hint hear"
CALENDARS="list road board tape radio sound city space"
SECTIONS="gen notch fx sounds cal meet hint mirror flag claude keys"
MIXES=30
HINTS="off ready starting meeting hearing searching deeper answer none limit nologin leaving pinned many"

if $README; then
    # A plain backdrop keeps the files small.
    common="--scale $SCALE --screen 720 --backdrop 4a4f9c --time 600 --tick 7"
    add claude --state ask --mode card $common
    add day --state soon,work --mode full $common
    add recording --state rec,work --mode full --calendar road $common
    add summary --state ready --mode card $common
    add bar --mix 22 --mode shut $common
    add settings --settings fx --scale "$SCALE" --backdrop 4a4f9c --time 1200
    add reader --reader summary --scale "$SCALE" --backdrop 4a4f9c
    for calendar in $CALENDARS; do
        add "calendar-$calendar" --state idle --mode full --calendar "$calendar" --event 2 --scale 1 --screen 640 --backdrop 4a4f9c
    done
else
    for lang in en ru; do
        mkdir -p "$OUT/$lang"
        common="--lang $lang --scale $SCALE"
        for state in $STATES; do
            for mode in card full; do add "$lang/state-$state-$mode" --state "$state" --mode "$mode" $common; done
        done
        for mix in $(seq -w 1 "$MIXES"); do
            for mode in shut card full; do add "$lang/mix-$mix-$mode" --mix "$mix" --mode "$mode" $common; done
        done
        for calendar in $CALENDARS; do
            add "$lang/calendar-$calendar" --state idle --mode full --calendar "$calendar" --event 2 $common
        done
        for section in $SECTIONS; do add "$lang/settings-$section" --settings "$section" $common; done
        for tab in rec ask flag hint; do add "$lang/settings-fx-$tab" --settings fx --tab "$tab" $common; done
        for hints in $HINTS; do add "$lang/hints-$hints" --hints "$hints" --mode shut $common; done
        for hints in off ready hearing nologin; do add "$lang/hints-$hints-full" --hints "$hints" --mode full $common; done
        for light in spark crabs wave; do add "$lang/state-rec-$light" --state rec --work "$light" $common; done
        for text in summary transcript; do add "$lang/reader-$text" --reader "$text" $common; done
        add "$lang/reader-narrow" --reader transcript --width 480 --height 420 --no-sound $common
        add "$lang/reader-failed" --reader summary --failed-recordings --recording release $common
        add "$lang/reader-transcribing" --reader transcript --state trans $common
    done
fi
mkdir -p "$OUT"

paint() {
    name="$1"
    shift
    limit=()
    if command -v timeout >/dev/null; then limit=(timeout 60); fi
    rm -f "$OUT/$name.png"
    # The usage that follows the message is of no help here.
    if ! message="$(${limit[@]+"${limit[@]}"} "$APP" --snapshot "$OUT/$name.png" "$@" 2>&1)" || [[ ! -s "$OUT/$name.png" ]]; then
        echo "Failed: $name. ${message%%$'\n'*}" >&2
        return 1
    fi
}
export -f paint

xargs -P 2 -L 1 bash -c 'paint "$@"' paint < "$JOBS" || { echo "Some pictures are missing" >&2; exit 1; }
echo "$(wc -l < "$JOBS" | tr -d ' ') pictures: $OUT"
