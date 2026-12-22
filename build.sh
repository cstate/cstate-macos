#!/bin/zsh
set -euo pipefail

script_dir="${0:A:h}"
build_dir="${CSTATE_BUILD_DIR:-$script_dir/build}"
app_dir="$build_dir/cState.app"
arch_dir="$build_dir/arch"
helper_arch_dir="$build_dir/helper-arch"
power_arch_dir="$build_dir/power-helper-arch"
power_executable="$app_dir/Contents/Resources/CStatePowerHelper"
asset_info_plist="$build_dir/asset-info.plist"
helper_executable="$app_dir/Contents/Resources/CStateFanHelper"
helper_plist_dir="$app_dir/Contents/Library/LaunchDaemons"
helper_plist_name="com.uncascade.cstate.macos.fanhelper.plist"
signing_identity="${CSTATE_SIGNING_IDENTITY:--}"
allow_development_signing="${CSTATE_ALLOW_DEVELOPMENT_SIGNING:-0}"
provisioning_profile="${CSTATE_PROVISIONING_PROFILE:-}"
module_cache_dir="${CLANG_MODULE_CACHE_PATH:-$build_dir/module-cache}"
export CLANG_MODULE_CACHE_PATH="$module_cache_dir"

rm -rf "$app_dir" "$arch_dir" "$helper_arch_dir" "$power_arch_dir"
rm -f "$asset_info_plist"
mkdir -p \
  "$app_dir/Contents/MacOS" \
  "$app_dir/Contents/Resources" \
  "$helper_plist_dir" \
  "$arch_dir" \
  "$helper_arch_dir" \
  "$power_arch_dir" \
  "$module_cache_dir"
cp "$script_dir/Info.plist" "$app_dir/Contents/Info.plist"
if [[ -n "$provisioning_profile" ]]; then
  if [[ ! -f "$provisioning_profile" ]]; then
    echo "The provisioning profile at CSTATE_PROVISIONING_PROFILE was not found."
    exit 1
  fi
  # Development-signed direct builds with iCloud/helper entitlements need the
  # matching profile embedded before signing. macOS 27 otherwise refuses to
  # spawn the bundle even though codesign verification succeeds.
  cp "$provisioning_profile" "$app_dir/Contents/embedded.provisionprofile"
elif [[ "$allow_development_signing" == "1" && "$signing_identity" != "-" ]]; then
  echo "Development signing requires CSTATE_PROVISIONING_PROFILE."
  exit 1
fi
cp \
  "$script_dir/Config/FanHelper/$helper_plist_name" \
  "$helper_plist_dir/$helper_plist_name"
cp "$script_dir/Config/PowerHelper/com.uncascade.cstate.macos.powerhelper.plist" "$helper_plist_dir/"
cp "$script_dir/THIRD_PARTY_NOTICES.md" "$app_dir/Contents/Resources/"

# The skills helper (plan 025): the pinned `skills` package runs with the person's own Node, so installs match
# `npx skills`. Only the direct build gets it; the App Store build copies the command instead.
cli_dir="$script_dir/../cstate-cli"
skills_dir="$app_dir/Contents/Resources/cstate-skills"
if [[ -f "$cli_dir/lib/skills-helper.js" && -d "$cli_dir/node_modules/skills" ]]; then
  mkdir -p "$skills_dir/lib" "$skills_dir/node_modules"
  cp "$cli_dir/lib/skills-helper.js" "$skills_dir/lib/"
  print -r -- '{"private": true, "type": "module"}' > "$skills_dir/package.json"
  for package in skills nostics tar yaml; do cp -R "$cli_dir/node_modules/$package" "$skills_dir/node_modules/"; done
else
  echo "Skipping the skills helper: run npm install in ../cstate-cli first."
fi

# Shortcuts, Siri and Spotlight read the app's actions from Metadata.appintents. Xcode makes it by itself; here the
# compiler writes the constant values of these protocols, and appintentsmetadataprocessor turns them into the file.
intent_protocols="$arch_dir/intent-protocols.json"
print -r -- '["AnyResolverProviding","AppEntity","AppEnum","AppExtension","AppIntent","AppIntentsPackage","AppShortcutProviding","AppShortcutsProvider","AppUnionValue","AppUnionValueCasesProviding","DynamicOptionsProvider","EntityQuery","ExtensionPointDefining","IntentValueQuery","Resolver","TransientEntity","_AssistantIntentsProvider","_GenerativeFunctionExtractable","_IntentValueRepresentable"]' > "$intent_protocols"

for arch in arm64 x86_64; do
  xcrun swiftc \
    -O \
    -whole-module-optimization \
    -module-name cState \
    -emit-const-values-path "$arch_dir/cState-$arch.swiftconstvalues" \
    -Xfrontend -const-gather-protocols-file -Xfrontend "$intent_protocols" \
    -parse-as-library \
    -target "$arch-apple-macos13.0" \
    -framework AppKit \
    -framework IOKit \
    -framework SwiftUI \
    -framework Charts \
    -framework Security \
    -framework ServiceManagement \
    -lsqlite3 \
    "$script_dir/Sources/CState/"*.swift \
    "$script_dir/Sources/CStateUI/"*.swift \
    "$script_dir/Sources/Shared/CompanionLiveActivityModels.swift" \
    "$script_dir/Sources/Shared/SharedContextIntake.swift" \
    "$script_dir/Sources/CStatePowerProtocol/"*.swift \
    "$script_dir/Sources/CStateFanProtocol/"*.swift \
    -o "$arch_dir/CState-$arch"

  xcrun swiftc \
    -O \
    -parse-as-library \
    -target "$arch-apple-macos13.0" \
    -framework AppKit \
    -framework IOKit \
    -framework Security \
    -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist \
    -Xlinker "$script_dir/Config/FanHelper/Info.plist" \
    "$script_dir/Sources/CState/CoolingTelemetry.swift" \
    "$script_dir/Sources/CStateFanProtocol/"*.swift \
    "$script_dir/Sources/CStateFanHelper/"*.swift \
    -o "$helper_arch_dir/CStateFanHelper-$arch"
  xcrun swiftc \
    -O -parse-as-library -target "$arch-apple-macos13.0" \
    -framework Foundation -framework IOKit -framework Security \
    "$script_dir/Sources/CStatePowerProtocol/"*.swift \
    "$script_dir/Sources/CStatePowerHelper/"*.swift \
    "$script_dir/Sources/CStateFanHelper/SystemPowerObserver.swift" \
    -o "$power_arch_dir/CStatePowerHelper-$arch"
done

xcrun lipo -create \
  "$power_arch_dir/CStatePowerHelper-arm64" \
  "$power_arch_dir/CStatePowerHelper-x86_64" \
  -output "$power_executable"

xcrun lipo -create \
  "$arch_dir/CState-arm64" \
  "$arch_dir/CState-x86_64" \
  -output "$app_dir/Contents/MacOS/CState"

print -rl -- "$script_dir/Sources/CState/"*.swift "$script_dir/Sources/CStateUI/"*.swift "$script_dir/Sources/Shared/CompanionLiveActivityModels.swift" \
  "$script_dir/Sources/Shared/SharedContextIntake.swift" "$script_dir/Sources/CStatePowerProtocol/"*.swift "$script_dir/Sources/CStateFanProtocol/"*.swift > "$arch_dir/intent-sources"
print -r -- "$arch_dir/cState-arm64.swiftconstvalues" > "$arch_dir/intent-values"
xcrun appintentsmetadataprocessor \
  --output "$app_dir/Contents/Resources" \
  --toolchain-dir "$(dirname "$(dirname "$(dirname "$(xcrun --find swiftc)")")")" \
  --module-name cState \
  --sdk-root "$(xcrun --sdk macosx --show-sdk-path)" \
  --xcode-version "$(xcodebuild -version | awk '/Build version/ { print $3 }')" \
  --platform-family macOS \
  --deployment-target 13.0 \
  --target-triple arm64-apple-macos13.0 \
  --bundle-identifier com.uncascade.cstate.macos \
  --binary-file "$arch_dir/CState-arm64" \
  --source-file-list "$arch_dir/intent-sources" \
  --swift-const-vals-list "$arch_dir/intent-values" \
  --compile-time-extraction --deployment-aware-processing --no-app-shortcuts-localization --force --quiet-warnings
if [[ ! -f "$app_dir/Contents/Resources/Metadata.appintents/extract.actionsdata" ]]; then
  echo "The App Intents metadata is missing: Shortcuts would show no cState actions."
  exit 1
fi

xcrun lipo -create \
  "$helper_arch_dir/CStateFanHelper-arm64" \
  "$helper_arch_dir/CStateFanHelper-x86_64" \
  -output "$helper_executable"

# The widget extension. It reads the short state copy the app writes to the shared app group.
widget_dir="$app_dir/Contents/PlugIns/cState Widgets.appex"
mkdir -p "$widget_dir/Contents/MacOS"
for arch in arm64 x86_64; do
  xcrun swiftc \
    -O -parse-as-library -application-extension \
    -target "$arch-apple-macos14.0" \
    -module-name cStateWidgets \
    -Xlinker -e -Xlinker _NSExtensionMain \
    "$script_dir/Sources/CStateWidgets/"*.swift \
    "$script_dir/Sources/CStateUI/CSSummary.swift" \
    -o "$arch_dir/cStateWidgets-$arch"
done
xcrun lipo -create "$arch_dir/cStateWidgets-arm64" "$arch_dir/cStateWidgets-x86_64" -output "$widget_dir/Contents/MacOS/cState Widgets"
# The widgets draw the font the person chose, so they carry the font files too.
mkdir -p "$widget_dir/Contents/Resources"
cp "$script_dir/Sources/CStateUI/Fonts/"*.ttf "$widget_dir/Contents/Resources/"
app_version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$script_dir/Info.plist")"
app_build="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$script_dir/Info.plist")"
sed -e 's/$(EXECUTABLE_NAME)/cState Widgets/' -e 's/$(PRODUCT_BUNDLE_IDENTIFIER)/com.uncascade.cstate.macos.widgets/' \
  -e 's/$(PRODUCT_NAME)/cState Widgets/' -e "s/\$(MARKETING_VERSION)/$app_version/" \
  -e "s/\$(CURRENT_PROJECT_VERSION)/$app_build/" -e 's/$(MACOSX_DEPLOYMENT_TARGET)/14.0/' \
  "$script_dir/AppStore/Widgets-Info.plist" > "$widget_dir/Contents/Info.plist"

# The Dock tile plug-in. The Dock loads it while cState is quit, to show the chosen Dock icon.
dock_tile_dir="$app_dir/Contents/PlugIns/cStateDockTile.docktileplugin"
mkdir -p "$dock_tile_dir/Contents/MacOS"
for arch in arm64 x86_64; do
  xcrun swiftc \
    -O -parse-as-library -emit-library \
    -target "$arch-apple-macos13.0" \
    -module-name cStateDockTile \
    "$script_dir/Sources/CStateDockTile/"*.swift \
    "$script_dir/Sources/CStateUI/CSAppIconArt.swift" \
    -o "$arch_dir/cStateDockTile-$arch"
done
xcrun lipo -create "$arch_dir/cStateDockTile-arm64" "$arch_dir/cStateDockTile-x86_64" -output "$dock_tile_dir/Contents/MacOS/cStateDockTile"
sed -e 's/$(EXECUTABLE_NAME)/cStateDockTile/' -e 's/$(PRODUCT_BUNDLE_IDENTIFIER)/com.uncascade.cstate.macos.docktile/' \
  -e 's/$(PRODUCT_NAME)/cStateDockTile/' -e "s/\$(MARKETING_VERSION)/$app_version/" \
  -e "s/\$(CURRENT_PROJECT_VERSION)/$app_build/" -e 's/$(MACOSX_DEPLOYMENT_TARGET)/13.0/' \
  "$script_dir/AppStore/DockTile-Info.plist" > "$dock_tile_dir/Contents/Info.plist"

cp "$script_dir/Sources/CStateUI/Fonts/"* "$app_dir/Contents/Resources/"
# The other Dock icons, rendered with their glass by render-icons.sh in the iOS repo.
cp -R "$script_dir/Assets/DockIcons" "$app_dir/Contents/Resources/"
xcrun actool \
  "$script_dir/AppStore/Assets.xcassets" \
  "$script_dir/Sources/CStateUI/Icons.xcassets" \
  "$script_dir/Assets/AppIcon.icon" \
  --compile "$app_dir/Contents/Resources" \
  --platform macosx \
  --minimum-deployment-target 13.0 \
  --app-icon AppIcon \
  --accent-color CStateAccent \
  --output-partial-info-plist "$asset_info_plist" \
  >/dev/null

xattr -cr "$app_dir"
# Finder metadata can be reattached to bundles when the repository is hosted
# in a synced folder. It makes an otherwise valid signature fail closed.
xattr -r -d com.apple.FinderInfo "$app_dir" 2>/dev/null || true
xattr -r -d 'com.apple.fileprovider.fpfs#P' "$app_dir" 2>/dev/null || true
# Passkeys need the associated domain. macOS refuses to launch an app whose
# profile does not allow it, so it is added only when the profile has it.
# Without it the app hides its passkey buttons.
app_entitlements="$script_dir/Config/Direct/CState.entitlements"
if [[ -n "$provisioning_profile" ]] && security cms -D -i "$provisioning_profile" 2>/dev/null | grep -q "com.apple.developer.associated-domains"; then
  cp "$app_entitlements" "$arch_dir/CState.entitlements"
  app_entitlements="$arch_dir/CState.entitlements"
  /usr/libexec/PlistBuddy -c "Add :com.apple.developer.associated-domains array" \
    -c "Add :com.apple.developer.associated-domains:0 string webcredentials:cloud.cstate.app" "$app_entitlements"
fi
helper_sign_arguments=(
  --force
  --options runtime
  --identifier com.uncascade.cstate.macos.fanhelper
  --entitlements "$script_dir/Config/FanHelper/CStateFanHelper.entitlements"
  --sign "$signing_identity"
)
app_sign_arguments=(
  --force
  --options runtime
  --identifier com.uncascade.cstate.macos
  --entitlements "$app_entitlements"
  --sign "$signing_identity"
)
if [[ "$signing_identity" != "-" ]]; then
  helper_sign_arguments+=(--timestamp)
  app_sign_arguments+=(--timestamp)
fi

codesign "${helper_sign_arguments[@]}" "$helper_executable"
power_sign_arguments=(--force --options runtime --identifier com.uncascade.cstate.macos.powerhelper --sign "$signing_identity")
if [[ "$signing_identity" != "-" ]]; then
  power_sign_arguments+=(--timestamp)
fi
codesign "${power_sign_arguments[@]}" "$power_executable"
widget_sign_arguments=(--force --options runtime --identifier com.uncascade.cstate.macos.widgets --entitlements "$script_dir/Config/Direct/Widgets.entitlements" --sign "$signing_identity")
if [[ "$signing_identity" != "-" ]]; then
  widget_sign_arguments+=(--timestamp)
fi
codesign "${widget_sign_arguments[@]}" "$widget_dir"
dock_tile_sign_arguments=(--force --options runtime --identifier com.uncascade.cstate.macos.docktile --sign "$signing_identity")
if [[ "$signing_identity" != "-" ]]; then
  dock_tile_sign_arguments+=(--timestamp)
fi
codesign "${dock_tile_sign_arguments[@]}" "$dock_tile_dir"
codesign "${app_sign_arguments[@]}" "$app_dir"

if [[ "$signing_identity" != "-" ]]; then
  helper_team_identifier="$(
    codesign -dvvv "$helper_executable" 2>&1 \
      | sed -n 's/^TeamIdentifier=//p'
  )"
  app_team_identifier="$(
    codesign -dvvv "$app_dir" 2>&1 \
      | sed -n 's/^TeamIdentifier=//p'
  )"
  helper_authority="$(
    codesign -dvvv "$helper_executable" 2>&1 \
      | awk -F= '$1 == "Authority" && !seen { print substr($0, 11); seen = 1 }'
  )"
  app_authority="$(
    codesign -dvvv "$app_dir" 2>&1 \
      | awk -F= '$1 == "Authority" && !seen { print substr($0, 11); seen = 1 }'
  )"
  if [[ "$helper_team_identifier" != "C43F5MKJF2" \
     || "$app_team_identifier" != "C43F5MKJF2" ]]; then
    echo "The app and helper must be signed by team C43F5MKJF2."
    exit 1
  fi
  if [[ "$helper_authority" == "Developer ID Application:"* \
     && "$app_authority" == "Developer ID Application:"* ]]; then
    :
  elif [[ "$helper_authority" == "Apple Development:"* \
       && "$app_authority" == "Apple Development:"* \
       && "$allow_development_signing" == "1" ]]; then
    :
  else
    echo "The app and helper require matching Developer ID Application signatures."
    echo "For a local build, set CSTATE_ALLOW_DEVELOPMENT_SIGNING=1 to accept matching Apple Development signatures."
    exit 1
  fi
else
  echo "Note: ad-hoc builds cannot register the signed cooling helper."
fi

codesign --verify --deep --strict "$app_dir"
plutil -lint "$helper_plist_dir/$helper_plist_name" >/dev/null
plutil -lint "$helper_plist_dir/com.uncascade.cstate.macos.powerhelper.plist" >/dev/null
echo "$app_dir"
