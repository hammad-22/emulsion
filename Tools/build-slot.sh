#!/bin/sh
# Runs a build or test command when one of this Mac's build slots is free, so parallel agent sessions queue instead of
# swapping. Usage: Tools/build-slot.sh swift test
# Slots are shared by every checkout. EMULSION_BUILD_SLOTS overrides the count (default: one per four cores).
# macOS frees a slot when this script ends, however it ends. HUP, INT and TERM are passed to the command first; after
# kill -9 on this script alone, the command runs on without a slot. After EMULSION_BUILD_SLOT_WAIT seconds (default
# 1800) the command starts without one, so a hung build can never block every session.
set -eu

[ $# -gt 0 ] || { echo "usage: $0 command [arguments]" >&2; exit 64; }
# A command already inside a slot must not wait for a second one.
[ -z "${EMULSION_IN_BUILD_SLOT:-}" ] || exec "$@"

cores=$(sysctl -n hw.ncpu)
slots=${EMULSION_BUILD_SLOTS:-$((cores / 4 > 0 ? cores / 4 : 1))}
case $slots in '' | *[!0-9]* | 0) echo "EMULSION_BUILD_SLOTS must be a positive whole number" >&2; exit 64 ;; esac
limit=${EMULSION_BUILD_SLOT_WAIT:-1800}
case $limit in '' | *[!0-9]*) echo "EMULSION_BUILD_SLOT_WAIT must be a whole number of seconds" >&2; exit 64 ;; esac
folder=${EMULSION_BUILD_SLOT_DIR:-$HOME/Library/Caches/emulsion-build-slots}
if ! (mkdir -p "$folder" && : >>"$folder/1") 2>/dev/null; then
  echo "build-slot: can't write to $folder, starting without a slot" >&2
  EMULSION_IN_BUILD_SLOT=1 exec "$@"
fi

waited=0
while :; do
  slot=1
  while [ "$slot" -le "$slots" ]; do
    exec 9>"$folder/$slot"
    if lockf -s -t 0 9; then
      [ "$waited" -eq 0 ] || echo "build-slot: started after ${waited}s" >&2
      # The command must not inherit the lock: a daemon it leaves behind would hold the slot.
      EMULSION_IN_BUILD_SLOT=1 "$@" <&0 9>&- &
      command=$!
      trap 'kill -TERM "$command" 2>/dev/null || :' HUP INT TERM
      status=0
      wait "$command" || status=$?
      # A signal ends `wait` early; keep the slot until the command is gone.
      while kill -0 "$command" 2>/dev/null; do
        status=0
        wait "$command" || status=$?
      done
      exit "$status"
    fi
    slot=$((slot + 1))
  done
  if [ "$waited" -ge "$limit" ]; then
    echo "build-slot: no slot after ${waited}s, starting without one" >&2
    exec 9>&-
    EMULSION_IN_BUILD_SLOT=1 exec "$@"
  fi
  [ $((waited % 300)) -ne 0 ] ||
    echo "build-slot: all $slots slots are busy; waited ${waited}s, starting without one after ${limit}s" >&2
  sleep 2
  waited=$((waited + 2))
done
