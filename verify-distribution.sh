#!/bin/zsh
set -euo pipefail
script_dir="${0:A:h}"
for entitlements in "$script_dir/AppStore/CState.entitlements" "$script_dir/Config/Direct/CState.entitlements"; do
  test "$(/usr/libexec/PlistBuddy -c 'Print :com.apple.developer.icloud-container-environment' "$entitlements")" = Production
  test "$(/usr/libexec/PlistBuddy -c 'Print :com.apple.developer.icloud-container-identifiers:0' "$entitlements")" = iCloud.com.uncascade.cstate
done
test "$(/usr/libexec/PlistBuddy -c 'Print :com.apple.developer.icloud-container-environment' "$script_dir/AppStore/CState.Debug.entitlements")" = Development
test "$(plutil -extract CFBundleIdentifier raw "$script_dir/Info.plist")" = com.uncascade.cstate.macos
test "$(plutil -extract CFBundleDisplayName raw "$script_dir/Info.plist")" = cState
echo "cState macOS distribution configuration passed"
