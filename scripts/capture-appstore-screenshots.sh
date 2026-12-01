#!/usr/bin/env bash
# Build GotChores and capture App Store screenshots from booted iOS simulators.
# Does not archive, sign for distribution, or talk to App Store Connect.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

DERIVED="${DERIVED_DATA_PATH:-${RUNNER_TEMP:-/tmp}/gotchores-screenshots-derived}"
OUT_ROOT="$ROOT/appstore-screenshots"
BUNDLE_ID="com.gotchores.app"
CREATED_UDIDS=()

cleanup() {
  local udid
  for udid in "${CREATED_UDIDS[@]+"${CREATED_UDIDS[@]}"}"; do
    xcrun simctl shutdown "$udid" >/dev/null 2>&1 || true
    xcrun simctl delete "$udid" >/dev/null 2>&1 || true
  done
}
trap cleanup EXIT

select_released_xcode() {
  python3 - << 'PY'
import glob, os, re
best = None
best_ver = ()
for path in glob.glob("/Applications/Xcode*.app"):
    base = os.path.basename(path)
    if re.search(r"beta|rc", base, re.I):
        continue
    match = re.search(r"Xcode_(\d+(?:\.\d+)*)", base)
    if not match:
        continue
    ver = tuple(int(part) for part in match.group(1).split("."))
    if ver > best_ver:
        best_ver = ver
        best = path
if not best:
    raise SystemExit("No released Xcode_*.app found")
print(best)
PY
}

echo "Selecting the newest released Xcode"
XCODE_APP="$(select_released_xcode)"
echo "Selected Xcode app: $XCODE_APP"
sudo xcode-select -s "$XCODE_APP/Contents/Developer"
xcodebuild -version
if xcodebuild -version 2>&1 | grep -qi beta; then
  echo "Refusing to capture screenshots with a beta Xcode"
  exit 1
fi

echo "Installed simulators:"
xcrun simctl list devices available

CANDIDATES="${RUNNER_TEMP:-/tmp}/gotchores-simulator-candidates.txt"
python3 - << 'PY' > "$CANDIDATES"
import json, re, subprocess, sys
raw = subprocess.check_output(["xcrun", "simctl", "list", "devices", "available", "-j"], text=True)
data = json.loads(raw)

def version_of(runtime):
    match = re.search(r"iOS[- ](\d+)[-.](\d+)(?:[-.](\d+))?", runtime)
    if not match:
        return None
    return tuple(int(part) for part in match.groups() if part is not None)

found = {}
for runtime, devices in data.get("devices", {}).items():
    ver = version_of(runtime)
    if ver is None:
        continue
    for device in devices:
        if not device.get("isAvailable"):
            continue
        name = device["name"]
        current = found.get(name)
        if current is None or ver > current[0]:
            found[name] = (ver, runtime, name)

def emit(kind, names):
    wrote = False
    for name in names:
        if name in found:
            _, runtime, device_name = found[name]
            print(f"{kind}\t{device_name}\t{runtime}")
            wrote = True
    if not wrote:
        print(f"MISSING {kind}. Known devices:", file=sys.stderr)
        for name in sorted(found):
            print(f"  {name} @ {found[name][1]}", file=sys.stderr)
        raise SystemExit(f"No simulator named {names}")

emit("iphone", ["iPhone 17 Pro Max", "iPhone 16 Pro Max"])
emit("ipad", ["iPad Pro 13-inch (M4)"])
PY

echo "Candidate simulators:"
cat "$CANDIDATES"

echo "Building GotChores for the iOS Simulator (no distribution signing)"
xcodebuild \
  -project ios/GotChores/GotChores.xcodeproj \
  -scheme GotChores \
  -configuration Debug \
  -sdk iphonesimulator \
  -destination "generic/platform=iOS Simulator" \
  -derivedDataPath "$DERIVED" \
  CODE_SIGN_STYLE=Automatic \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="-" \
  build

APP_PATH="$(find "$DERIVED/Build/Products" -path '*iphonesimulator/GotChores.app' -type d | head -n 1)"
if [[ -z "$APP_PATH" ]]; then
  echo "Simulator build did not produce GotChores.app"
  exit 1
fi
echo "Built $APP_PATH"

pixel_size() {
  local file="$1"
  local width height
  width="$(sips -g pixelWidth "$file" | awk '/pixelWidth/ {print $2}')"
  height="$(sips -g pixelHeight "$file" | awk '/pixelHeight/ {print $2}')"
  echo "$width $height"
}

set_status_bar() {
  local udid="$1"
  # Includes the requested 9:41 / 100% battery override, plus signal and Wi-Fi
  # so the bar is not left in a searching state.
  if ! xcrun simctl status_bar "$udid" override \
      --time 9:41 \
      --batteryLevel 100 \
      --batteryState charged \
      --wifiMode active \
      --wifiBars 3 \
      --cellularMode active \
      --cellularBars 4 \
      --dataNetwork wifi; then
    echo "Full status bar override failed; applying time and battery only"
    xcrun simctl status_bar "$udid" override --time 9:41 --batteryLevel 100
  fi
}

prepare_device() {
  local udid="$1"
  xcrun simctl boot "$udid" || true
  xcrun simctl bootstatus "$udid" -b
  open -a Simulator --args -CurrentDeviceUDID "$udid" || true
  xcrun simctl ui "$udid" appearance light || true
  xcrun simctl ui "$udid" orientation portrait || true
  set_status_bar "$udid"
  sleep 2
}

capture_screen() {
  local udid="$1"
  local screen="$2"
  local dest="$3"
  local wait_s="$4"
  xcrun simctl terminate "$udid" "$BUNDLE_ID" >/dev/null 2>&1 || true
  xcrun simctl ui "$udid" orientation portrait || true
  set_status_bar "$udid"
  local launched
  launched="$(xcrun simctl launch "$udid" "$BUNDLE_ID" -GotChoresScreenshotSeed -GotChoresScreenshotScreen "$screen")"
  echo "Launched $screen: $launched"
  sleep "$wait_s"
  local listing
  listing="$(xcrun simctl spawn "$udid" launchctl list 2>/dev/null || true)"
  if ! grep -q "$BUNDLE_ID" <<< "$listing"; then
    echo "Warning: $BUNDLE_ID was not listed by launchctl after launching $screen; capturing the screen anyway"
    xcrun simctl spawn "$udid" log show --last 1m --predicate 'processImagePath CONTAINS "GotChores"' --style compact || true
  fi
  mkdir -p "$(dirname "$dest")"
  if ! xcrun simctl io "$udid" screenshot --type=png --mask=ignored "$dest"; then
    echo "screenshot --mask=ignored failed; retrying without a mask"
    xcrun simctl io "$udid" screenshot --type=png "$dest"
  fi
  echo "Captured $dest: $(pixel_size "$dest")"
}

capture_family() {
  local kind="$1"
  local expected_w="$2"
  local expected_h="$3"
  local out_dir="$4"
  shift 4
  local screens=("$@")
  local line name runtime udid first dest size w h
  while IFS=$'\t' read -r line name runtime; do
    [[ "$line" == "$kind" ]] || continue
    echo "Trying $name on $runtime"
    udid="$(xcrun simctl create "GotChores-${kind}" "$name" "$runtime")"
    CREATED_UDIDS+=("$udid")
    prepare_device "$udid"
    xcrun simctl install "$udid" "$APP_PATH"
    xcrun simctl privacy "$udid" grant camera "$BUNDLE_ID" || true
    xcrun simctl privacy "$udid" grant photos "$BUNDLE_ID" || true
    rm -rf "$out_dir"
    mkdir -p "$out_dir"
    first="${screens[0]}"
    dest="$out_dir/${first}.png"
    if ! capture_screen "$udid" "${first#*-}" "$dest" 8; then
      xcrun simctl shutdown "$udid" >/dev/null 2>&1 || true
      xcrun simctl delete "$udid" || true
      continue
    fi
    # Filename is NN-screen-id.png; the launch argument is the screen id.
    size="$(pixel_size "$dest")"
    w="${size%% *}"
    h="${size##* }"
    if [[ "$w" != "$expected_w" || "$h" != "$expected_h" ]]; then
      echo "$name produced ${w}x${h}, expected ${expected_w}x${expected_h}; trying the next simulator"
      xcrun simctl shutdown "$udid" >/dev/null 2>&1 || true
      xcrun simctl delete "$udid" || true
      rm -f "$dest"
      continue
    fi
    local spec screen_id
    for spec in "${screens[@]:1}"; do
      dest="$out_dir/${spec}.png"
      screen_id="${spec#*-}"
      capture_screen "$udid" "$screen_id" "$dest" 5
      size="$(pixel_size "$dest")"
      w="${size%% *}"
      h="${size##* }"
      if [[ "$w" != "$expected_w" || "$h" != "$expected_h" ]]; then
        echo "$dest is ${w}x${h}, expected ${expected_w}x${expected_h}"
        exit 1
      fi
    done
    xcrun simctl shutdown "$udid" >/dev/null 2>&1 || true
    xcrun simctl delete "$udid" || true
    echo "Finished $kind on $name"
    return 0
  done < "$CANDIDATES"
  echo "No $kind simulator produced ${expected_w}x${expected_h} screenshots"
  exit 1
}

# Filename prefix is only for ordering. The part after the first hyphen is the launch screen id.
IPHONE_SCREENS=(
  "01-kid-missions"
  "02-kid-rewards"
  "03-parent-hub"
  "04-parent-pairing"
  "05-onboarding"
)
IPAD_SCREENS=(
  "01-kid-missions"
  "02-kid-rewards"
  "03-parent-hub"
  "04-parent-pairing"
  "05-onboarding"
)

capture_family iphone 1320 2868 "$OUT_ROOT/iphone69" "${IPHONE_SCREENS[@]}"
capture_family ipad 2064 2752 "$OUT_ROOT/ipad13" "${IPAD_SCREENS[@]}"

python3 -c "import PIL" 2>/dev/null || python3 -m pip install --user pillow || python3 -m pip install --user --break-system-packages pillow
python3 "$ROOT/scripts/verify-appstore-screenshots.py" "$OUT_ROOT"
rm -f "$CANDIDATES"
echo "Screenshot capture passed dimension and alpha checks"
