#!/usr/bin/env bash
# Boots iPhone simulators, launches the app on several screens (some with
# autoplay) and captures screenshots. Used by CI; uploads to the room server's
# private screenshot store when running inside GitHub Actions.
# Usage: tools/ci_screenshots.sh path/to/MergeParty.app
set -euo pipefail

APP="$1"
BUNDLE="com.cuven.mergeparty"
OUT="${RUNNER_TEMP:-/tmp}/shots"
UPLOAD="https://merge-party.cuven-team.workers.dev/ci/shots"
mkdir -p "$OUT"

xcrun simctl list devicetypes > "$OUT/devicetypes.txt"
# Discover any fold / posture controls for foldable simulators (iPhone Duo).
{ echo "== simctl help"; xcrun simctl help 2>&1; for c in io ui fold posture hinge; do echo "== simctl $c help"; xcrun simctl help "$c" 2>&1 | head -60; done; } > "$OUT/simctl-help.txt" 2>&1 || true
grep -iE "fold|posture|hinge|display|unfold" "$OUT/simctl-help.txt" | head -40 || true
xcrun simctl list runtimes > "$OUT/runtimes.txt"
cat "$OUT/runtimes.txt"

RUNTIME=$(xcrun simctl list runtimes -j | python3 -c '
import json, sys
rs = [r for r in json.load(sys.stdin)["runtimes"] if r.get("platform") == "iOS" and r.get("isAvailable")]
rs.sort(key=lambda r: [int(x) for x in r["version"].split(".")])
print(rs[-1]["identifier"])')
echo "Runtime: $RUNTIME"

# Newest available iOS runtime that supports a given device type identifier.
runtime_for() {
  xcrun simctl list runtimes -j | python3 -c '
import json, sys
dt = sys.argv[1]
rs = [r for r in json.load(sys.stdin)["runtimes"] if r.get("platform") == "iOS" and r.get("isAvailable")]
ok = [r for r in rs if any(t.get("identifier") == dt for t in r.get("supportedDeviceTypes", []))] or rs
ok.sort(key=lambda r: [int(x) for x in r["version"].split(".")])
print(ok[-1]["identifier"])' "$1"
}

pick_type() {
  xcrun simctl list devicetypes -j | python3 -c '
import json, re, sys
pat = re.compile(sys.argv[1])
types = [t for t in json.load(sys.stdin)["devicetypes"] if pat.search(t["name"])]
types.sort(key=lambda t: t["name"])
print(types[-1]["identifier"] if types else "")' "$1"
}

upload() {
  local file="$1" name="$2"
  if [ -n "${ACTIONS_ID_TOKEN_REQUEST_URL:-}" ]; then
    local token
    token=$(curl -sS -H "Authorization: bearer $ACTIONS_ID_TOKEN_REQUEST_TOKEN" \
      "$ACTIONS_ID_TOKEN_REQUEST_URL&audience=merge-party-shots" | python3 -c 'import json,sys; print(json.load(sys.stdin)["value"])')
    curl -sS -X PUT -H "Authorization: Bearer $token" --data-binary @"$file" "$UPLOAD/$name" || true
    echo
  fi
}

# Runs a command with a time limit in seconds (macOS has no `timeout`): a stuck simulator
# command (or an app that never finishes launching) is reported instead of stalling the job.
limit() {
  local secs="$1"; shift
  perl -e 'alarm shift; exec @ARGV' "$secs" "$@"
}

shoot() {
  local udid="$1" tag="$2" screen="$3" wait="$4"; shift 4
  limit 30 xcrun simctl terminate "$udid" "$BUNDLE" >/dev/null 2>&1 || true
  if ! limit 60 xcrun simctl launch "$udid" "$BUNDLE" -uiScreen "$screen" "$@" >/dev/null; then
    echo "TIMEOUT launching $tag-$screen (captured anyway)"
  fi
  sleep "$wait"
  local f="$OUT/$tag-$screen.png"
  local err
  if err=$(limit 40 xcrun simctl io "$udid" screenshot "$f" 2>&1 >/dev/null); then
    echo "captured $f"
    upload "$f" "$tag-$screen.png"
  else
    # Devices with several displays (iPhone Duo: outer + inner) need --display.
    local ids
    ids=$(echo "$err" | grep -oE -- '--display=[0-9]+' | cut -d= -f2 | sort -u)
    if [ -z "$ids" ]; then echo "$err"; return; fi
    for id in $ids; do
      local g="$OUT/$tag-$screen-d$id.png"
      limit 40 xcrun simctl io "$udid" screenshot --display="$id" "$g" >/dev/null 2>&1 && {
        echo "captured $g"
        upload "$g" "$tag-$screen-d$id.png"
      }
    done
  fi
}

run_device() {
  local tag="$1" type="$2" variant="${3:-}"
  [ -z "$type" ] && { echo "no device type for $tag"; return; }
  local udid rt
  rt=$(runtime_for "$type")
  echo "Creating $tag ($type) on $rt"
  udid=$(xcrun simctl create "shots-$tag" "$type" "$rt") || { echo "could not create $tag"; return; }
  xcrun simctl boot "$udid"
  xcrun simctl bootstatus "$udid" -b >/dev/null
  xcrun simctl status_bar "$udid" override --time "9:41" --batteryLevel 100 --cellularBars 4 >/dev/null 2>&1 || true
  xcrun simctl install "$udid" "$APP"
  xcrun simctl io "$udid" enumerate > "$OUT/$tag-enumerate.txt" 2>&1 || true
  if [ "$variant" = "inner" ] || [ "$variant" = "inner-land" ]; then
    # Unfold: power the inner display on and the outer one off.
    local inner outer
    inner=$(grep -oiE 'screen ?id[^0-9]*[0-9]+' "$OUT/$tag-enumerate.txt" | grep -oE '[0-9]+' | sort -n | tail -1)
    outer=$(grep -oiE 'screen ?id[^0-9]*[0-9]+' "$OUT/$tag-enumerate.txt" | grep -oE '[0-9]+' | sort -n | head -1)
    inner=${inner:-3}; outer=${outer:-1}
    echo "unfold: inner=$inner outer=$outer"
    xcrun simctl io "$udid" screenConfig --display="$inner" power on || true
    xcrun simctl io "$udid" screenConfig --display="$outer" power off || true
    if [ "$variant" = "inner-land" ]; then
      xcrun simctl io "$udid" screenConfig --display="$inner" geometry 2853x2007 || \
      xcrun simctl io "$udid" screenConfig --display="$inner" geometry 951x669@3 || true
    fi
    sleep 3
  fi
  upload "$OUT/$tag-enumerate.txt" "$tag-enumerate.txt"
  if [ -n "$variant" ]; then
    shoot "$udid" "$tag" home 6 -uiUnlockAll YES
    shoot "$udid" "$tag" solo 25 -uiAutoplay YES -uiSet B
    shoot "$udid" "$tag" versus 45 -uiAutoplay YES -uiSet C
    xcrun simctl shutdown "$udid" || true
    return
  fi
  shoot "$udid" "$tag" home 6 -uiUnlockAll YES
  shoot "$udid" "$tag" tutorial 8
  shoot "$udid" "$tag" picker 9
  shoot "$udid" "$tag" album 8
  shoot "$udid" "$tag" album3d 9 -uiUnlockAll YES -uiCharacter 22
  shoot "$udid" "$tag" lobby 8
  shoot "$udid" "$tag" settings 9
  shoot "$udid" "$tag" solo 28 -uiAutoplay YES -uiSet B
  shoot "$udid" "$tag" versus 50 -uiAutoplay YES -uiSet C
  shoot "$udid" "$tag" result 75 -uiAutoplay YES -uiTurns 5
  xcrun simctl shutdown "$udid" || true
}

# Layout checks at iPhone Duo screen sizes (inner landscape / inner portrait / outer),
# rendered through the app's -uiCanvas option on a regular simulator.
run_canvas() {
  local type="$1" rt udid
  rt=$(runtime_for "$type")
  udid=$(xcrun simctl create "shots-canvas" "$type" "$rt") || return
  xcrun simctl boot "$udid"
  xcrun simctl bootstatus "$udid" -b >/dev/null
  xcrun simctl install "$udid" "$APP"
  for c in 951x669 669x951 466x678; do
    shoot "$udid" "canvas$c" versus 40 -uiAutoplay YES -uiSet C -uiCanvas "$c"
    shoot "$udid" "canvas$c" solo 22 -uiAutoplay YES -uiSet A -uiCanvas "$c"
  done
  shoot "$udid" "canvas951x669" home 6 -uiCanvas 951x669
  xcrun simctl shutdown "$udid" || true
}

PHONE=$(pick_type '^iPhone 1[6-9]( Pro)?$')
DUO=$(pick_type 'iPhone Duo')
echo "Phone: $PHONE  Duo: $DUO"
upload "$OUT/devicetypes.txt" "devicetypes.txt"
upload "$OUT/simctl-help.txt" "simctl-help.txt"
run_device duo "$DUO"
run_device phone "$PHONE"
run_canvas "$PHONE"
ls -la "$OUT"
