#!/bin/zsh
set -euo pipefail
repo_dir="${0:A:h:h:h}"
output_dir="${CSTATE_DEVICE_RENDER_OUTPUT:-$repo_dir/build/device-renders}"
app_dir="$output_dir/cState Readout Fixtures.app"
mkdir -p "$app_dir/Contents/MacOS" "$app_dir/Contents/Resources"
cp "$repo_dir/THIRD_PARTY_NOTICES.md" "$app_dir/Contents/Resources/"
cat > "$app_dir/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>com.uncascade.cstate.device-render-fixture</string><key>CFBundleExecutable</key><string>Readouts</string><key>LSUIElement</key><true/></dict></plist>
PLIST
xcrun actool "$repo_dir/AppStore/Assets.xcassets" --compile "$app_dir/Contents/Resources" --platform macosx --minimum-deployment-target 13.0 > "$output_dir/assets.log" 2>&1
xcrun swiftc -parse-as-library -target "$(uname -m)-apple-macos13.0" \
  "$repo_dir/Sources/CState/MonitorBotClient.swift" \
  "$repo_dir/Sources/CState/MonitorBotView.swift" \
  "$repo_dir/Sources/CState/CStateNavigationSupport.swift" \
  "$repo_dir/Sources/CState/MonitorBotIncidentEditor.swift" \
  "$repo_dir/Sources/CState/MonitorBotIncidents.swift" \
  "$repo_dir/Sources/CState/CStateDeviceHealth.swift" \
  "$repo_dir/Sources/CState/CStateDeviceReadouts.swift" \
  "$repo_dir/Tests/Devices/RenderReadouts.swift" \
  -o "$app_dir/Contents/MacOS/Readouts"
"$app_dir/Contents/MacOS/Readouts" "$output_dir"
