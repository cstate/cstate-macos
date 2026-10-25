#!/bin/zsh
set -euo pipefail
script_dir="${0:A:h}"
derived_data_dir="$script_dir/build/app-store-test"
app_dir="$derived_data_dir/Build/Products/Release/cState.app"
"$script_dir/verify-distribution.sh"
xcodebuild -quiet -project "$script_dir/cState.xcodeproj" -scheme cState \
  -configuration Release -derivedDataPath "$derived_data_dir" \
  CODE_SIGNING_ALLOWED=NO build
executable="$app_dir/Contents/MacOS/cState"
test -x "$executable"
executable_strings="$(strings -a "$executable")"
if grep -Eq '/bin/ps|/usr/bin/pmset|pmset disablesleep|displaysleepnow|AppleSMC|fanhelper|powerhelper|FNum|F0Tg|Ftst|Cooling helper|Cooling Diagnostics' <<<"$executable_strings"; then
  echo "App Store build contains a sandbox-incompatible command."
  exit 1
fi
test ! -e "$app_dir/Contents/Resources/CStateFanHelper"
test ! -e "$app_dir/Contents/Resources/CStatePowerHelper"
test ! -d "$app_dir/Contents/Library/LaunchDaemons"
test "$(plutil -extract CFBundleIdentifier raw "$app_dir/Contents/Info.plist")" = com.uncascade.cstate.macos
test "$(plutil -extract CFBundleDisplayName raw "$app_dir/Contents/Info.plist")" = cState
test -f "$app_dir/Contents/Resources/PrivacyInfo.xcprivacy"
echo "cState sandboxed macOS build passed"
