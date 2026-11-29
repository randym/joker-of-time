#!/usr/bin/env bash
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$REPO_ROOT"

DMG_FINAL="$REPO_ROOT/dist/Joker of Time.dmg"
if [[ ! -f "$DMG_FINAL" ]]; then
  echo "No dist/Joker of Time.dmg: run yarn run release first."
  exit 1
fi

FAILED=0
# Each check runs whatever the ones before it found, so one run shows every outcome; hence no set -e
check() {
  local name="$1"
  shift
  echo "$name..."
  if "$@"; then
    echo "Passed: $name"
  else
    echo "FAILED: $name"
    FAILED=1
    return 1
  fi
}

# Given --mountPoint, diskutil image attach still mounted the volume in /Volumes, so the mount point is the one its output names
attach_read_only() {
  local attach_output
  attach_output="$(diskutil image attach --readOnly --mountOptions nobrowse "$DMG_FINAL" 2>&1)"
  local attach_status=$?
  echo "$attach_output"
  MOUNT_POINT="$(echo "$attach_output" | sed -n -E 's/^.*Apple_APFS_Volume[[:space:]]+(.*[^[:space:]])[[:space:]]*$/\1/p')"
  [[ "$attach_status" -eq 0 && -n "$MOUNT_POINT" ]]
}

check "Validating the DMG's stapled notarization ticket" xcrun stapler validate "$DMG_FINAL"
check "Checking the DMG with Gatekeeper" spctl -a -vv -t open --context context:primary-signature "$DMG_FINAL"

if check "Attaching the DMG read-only" attach_read_only; then
  check "Checking the app inside it with Gatekeeper" spctl -a -vv -t exec "$MOUNT_POINT/JokerOfTime.app"
  check "Ejecting the DMG" diskutil eject "$MOUNT_POINT"
fi

if [[ "$FAILED" -eq 1 ]]; then
  echo "Release checks failed (above)."
  exit 1
fi
echo "Done: dist/Joker of Time.dmg passed all four release checks"
