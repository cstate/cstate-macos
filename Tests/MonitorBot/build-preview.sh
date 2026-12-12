#!/bin/zsh
set -euo pipefail
repo_dir="${0:A:h:h:h}"
preview_dir="${CSTATE_NATIVE_PREVIEW_OUTPUT:-$repo_dir/build/native-preview}"
app_dir="$preview_dir/cState.app"
mkdir -p "$app_dir/Contents/MacOS" "$app_dir/Contents/Resources"
cp "$repo_dir/Info.plist" "$app_dir/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string "${CSTATE_NATIVE_PREVIEW_IDENTIFIER:-com.cstate.local-ui-preview}" "$app_dir/Contents/Info.plist"
plutil -replace CFBundleExecutable -string CState "$app_dir/Contents/Info.plist"
if [[ "${CSTATE_NATIVE_PREVIEW_APPEARANCE:-light}" == "dark" ]]; then
  plutil -replace NSRequiresAquaSystemAppearance -bool false "$app_dir/Contents/Info.plist"
  preview_swift_flags=(-DCSTATE_PREVIEW_DARK)
else
  preview_swift_flags=()
fi
if [[ "${CSTATE_NATIVE_PREVIEW_INCREASED_CONTRAST:-0}" == "1" ]]; then
  preview_swift_flags+=(-DCSTATE_PREVIEW_INCREASED_CONTRAST)
fi
if [[ "${CSTATE_NATIVE_PREVIEW_INACTIVE:-0}" == "1" ]]; then
  preview_swift_flags+=(-DCSTATE_PREVIEW_INACTIVE)
fi
if [[ "${CSTATE_NATIVE_PREVIEW_ACCESSIBILITY:-0}" == "1" ]]; then
  preview_swift_flags+=(-DCSTATE_PREVIEW_ACCESSIBILITY)
fi
cp "$repo_dir/Sources/CStateUI/Fonts/"* "$app_dir/Contents/Resources/"
xcrun actool "$repo_dir/AppStore/Assets.xcassets" "$repo_dir/Sources/CStateUI/Icons.xcassets" "$repo_dir/Assets/AppIcon.icon" --compile "$app_dir/Contents/Resources" --platform macosx --minimum-deployment-target 13.0 --app-icon AppIcon --accent-color CStateAccent --output-partial-info-plist "$preview_dir/asset-info.plist" >/dev/null
# Actual app shell, menus and Settings. Local-only compile mode leaves iCloud,
# automatic power actions, helper startup and login-item installation inactive.
xcrun swiftc "${preview_swift_flags[@]}" -DDEBUG -DCSTATE_UI_PREVIEW -parse-as-library -target "$(uname -m)-apple-macos13.0" \
  -framework AppKit -framework SwiftUI -framework Security -framework IOKit -framework Charts -framework ServiceManagement -lsqlite3 \
  "$repo_dir/Sources/CState/"*.swift "$repo_dir/Sources/CStateUI/"*.swift \
  "$repo_dir/Sources/Shared/CompanionLiveActivityModels.swift" "$repo_dir/Sources/Shared/SharedContextIntake.swift" \
  "$repo_dir/Sources/CStatePowerProtocol/"*.swift "$repo_dir/Sources/CStateFanProtocol/"*.swift \
  -o "$app_dir/Contents/MacOS/CState"
codesign --force --sign - "$app_dir"
printf '%s\n' "$app_dir"
