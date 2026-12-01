#!/usr/bin/env bash
# Full experiment matrix: 3 profiles x 3 scenarios x N repetitions.
# usage: run-all.sh [repetitions=3] [mode=silent]   (mode: silent|hard|both)
. "$(dirname "$0")/lib.sh"
N=${1:-3}; MODES=${2:-silent}; [ "$MODES" = both ] && MODES="silent hard"
for p in default tuned bfd; do
  "$ROOT/scripts/set-profile.sh" "$p"
  for m in $MODES; do
    for s in access link site; do
      for i in $(seq 1 "$N"); do "$ROOT/scripts/run-test.sh" "$s" "$m" "$i"; done
    done
  done
done
"$ROOT/scripts/set-profile.sh" default
python3 "$ROOT/analysis/summarize.py" "$ROOT/results"
