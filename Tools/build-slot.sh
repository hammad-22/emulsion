#!/bin/sh
# Runs a build or test command when one of this Mac's build slots is free, so parallel agent sessions queue instead of
# swapping. Usage: Tools/build-slot.sh swift test
# Slots are shared by every checkout. EMULSION_BUILD_SLOTS overrides the count (default: one per four cores).
set -eu

[ $# -gt 0 ] || { echo "usage: $0 command [arguments]" >&2; exit 64; }
# A command already inside a slot must not wait for a second one.
[ -z "${EMULSION_IN_BUILD_SLOT:-}" ] || exec "$@"

cores=$(sysctl -n hw.ncpu)
slots=${EMULSION_BUILD_SLOTS:-$((cores / 4 > 0 ? cores / 4 : 1))}
case $slots in '' | *[!0-9]* | 0) echo "EMULSION_BUILD_SLOTS must be a positive whole number" >&2; exit 64 ;; esac
folder=${EMULSION_BUILD_SLOT_DIR:-$HOME/Library/Caches/emulsion-build-slots}
mkdir -p "$folder"

waited=0
while :; do
  slot=1
  while [ "$slot" -le "$slots" ]; do
    exec 9>"$folder/$slot"
    if lockf -s -t 0 9; then
      [ "$waited" -eq 0 ] || echo "build-slot: started after ${waited}s" >&2
      status=0
      # The command must not inherit the lock: a daemon it leaves behind would hold the slot.
      EMULSION_IN_BUILD_SLOT=1 "$@" 9>&- || status=$?
      exit "$status"
    fi
    slot=$((slot + 1))
  done
  [ "$waited" -ne 0 ] || echo "build-slot: all $slots slots are busy, waiting" >&2
  sleep 2
  waited=$((waited + 2))
done
