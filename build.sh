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
# The profile of the site name extension (com.uncascade.cstate.macos.sitenames). Without it, the app has no site names.
site_names_profile="${CSTATE_SITE_NAMES_PROFILE:-}"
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
# The owners of internet addresses, for the Network page. build-address-owners.mjs makes it.
cp "$script_dir/Assets/address-owners.bin" "$app_dir/Contents/Resources/"

# The whole `cstate` command, with its packages. It runs with the person's own Node. The app links it into the PATH, starts
# the runner with it (Sources/CState/CStateCommand.swift) and installs skills with lib/skills-helper.js (plan 025), so
# installs match `npx skills`. Only the direct build gets it: the App Store build cannot start other programs.
cli_dir="$script_dir/../cstate-cli"
cli_app_dir="$app_dir/Contents/Resources/cstate-cli"
if [[ -f "$cli_dir/bin/cstate.js" && -d "$cli_dir/node_modules/commander" && -d "$cli_dir/node_modules/skills" ]]; then
  mkdir -p "$cli_app_dir"
  cp -R "$cli_dir/bin" "$cli_dir/lib" "$cli_dir/examples" "$cli_dir/package.json" "$cli_dir/README.md" "$cli_app_dir/"
  # Types and source maps are for development. Licenses stay.
  rsync -a --exclude '/node_modules/.bin' --exclude '/node_modules/.package-lock.json' --exclude '/node_modules/@types' --exclude '*.map' --exclude '*.d.ts' --exclude '*.d.mts' --exclude '*.d.cts' \
    "$cli_dir/node_modules" "$cli_app_dir/"
  chmod 755 "$cli_app_dir/bin/cstate.js"
  # A program inside the app needs its own signature. The packages are JavaScript only, and this keeps it that way.
  if [[ -n "$(find "$cli_app_dir/node_modules" -type f \( -name '*.node' -o -name '*.dylib' \) -print -quit)" ]]; then
    echo "A package of the cstate command has a native file. Sign it here before you ship it."
    exit 1
  fi
else
  echo "Skipping the cstate command: run npm install in ../cstate-cli first."
fi

# The whole cState Monitor server. The app runs it on this Mac for Security and for status pages in a git repository
# (Sources/CStateUI/CSDesk.swift), with the person's own Node. Only the direct build gets it, like the command above.
server_dir="$script_dir/../monitorbot"
server_app_dir="$app_dir/Contents/Resources/monitorbot"
if [[ -f "$server_dir/bin/desk.mjs" && -d "$server_dir/node_modules/yaml" ]]; then
  mkdir -p "$server_app_dir"
  for part in api bin config imports integrations migrations monitoring monitors response security setup utils workers index.js client.js control.js package.json LICENSE; do
    cp -R "$server_dir/$part" "$server_app_dir/"
  done
  rsync -a --exclude '/node_modules/.bin' --exclude '/node_modules/.package-lock.json' --exclude '/node_modules/@types' --exclude '*.map' --exclude '*.d.ts' --exclude '*.d.mts' --exclude '*.d.cts' \
    "$server_dir/node_modules" "$server_app_dir/"
  if [[ -n "$(find "$server_app_dir/node_modules" -type f \( -name '*.node' -o -name '*.dylib' \) -print -quit)" ]]; then
    echo "A package of cState Monitor has a native file. Sign it here before you ship it."
    exit 1
  fi
else
  echo "Skipping Security and git status pages: run npm install in ../monitorbot first."
fi

# The program that runs monitors on this Mac and holds the direct connections. ../monitorbot/engine/build.sh makes it.
# Only the direct build gets it: the App Store build cannot install a service.
monitor_source="$script_dir/../monitorbot/engine/dist/cstate-monitor-macos"
monitor_executable="$app_dir/Contents/Resources/cstate-monitor"
if [[ -f "$monitor_source" ]]; then
  cp "$monitor_source" "$monitor_executable"
  chmod 755 "$monitor_executable"
else
  echo "Skipping the monitor: run ./build.sh mac in ../monitorbot/engine first. This app cannot run monitors on the Mac."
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
    -O -whole-module-optimization -parse-as-library -application-extension \
    -target "$arch-apple-macos14.0" \
    -module-name cStateWidgets \
    -emit-const-values-path "$arch_dir/cStateWidgets-$arch.swiftconstvalues" \
    -Xfrontend -const-gather-protocols-file -Xfrontend "$intent_protocols" \
    -Xlinker -e -Xlinker _NSExtensionMain \
    "$script_dir/Sources/CStateWidgets/"*.swift \
    "$script_dir/Sources/CStateUI/CSSummary.swift" \
    "$script_dir/Sources/CStateUI/CSDeviceWidgetData.swift" \
    -o "$arch_dir/cStateWidgets-$arch"
done
xcrun lipo -create "$arch_dir/cStateWidgets-arm64" "$arch_dir/cStateWidgets-x86_64" -output "$widget_dir/Contents/MacOS/cState Widgets"
# The Control Center controls run App Intents in the extension, so it carries its own App Intents metadata.
print -rl -- "$script_dir/Sources/CStateWidgets/"*.swift "$script_dir/Sources/CStateUI/CSSummary.swift" "$script_dir/Sources/CStateUI/CSDeviceWidgetData.swift" > "$arch_dir/widget-intent-sources"
print -r -- "$arch_dir/cStateWidgets-arm64.swiftconstvalues" > "$arch_dir/widget-intent-values"
mkdir -p "$widget_dir/Contents/Resources"
xcrun appintentsmetadataprocessor \
  --output "$widget_dir/Contents/Resources" \
  --toolchain-dir "$(dirname "$(dirname "$(dirname "$(xcrun --find swiftc)")")")" \
  --module-name cStateWidgets \
  --sdk-root "$(xcrun --sdk macosx --show-sdk-path)" \
  --xcode-version "$(xcodebuild -version | awk '/Build version/ { print $3 }')" \
  --platform-family macOS \
  --deployment-target 14.0 \
  --target-triple arm64-apple-macos14.0 \
  --bundle-identifier com.uncascade.cstate.macos.widgets \
  --binary-file "$arch_dir/cStateWidgets-arm64" \
  --source-file-list "$arch_dir/widget-intent-sources" \
  --swift-const-vals-list "$arch_dir/widget-intent-values" \
  --compile-time-extraction --deployment-aware-processing --no-app-shortcuts-localization --force --quiet-warnings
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
profile_rights=""
if [[ -n "$provisioning_profile" ]]; then profile_rights="$(security cms -D -i "$provisioning_profile" 2>/dev/null || true)"; fi
if [[ "$profile_rights" == *com.apple.developer.associated-domains* || "$profile_rights" == *com.apple.developer.aps-environment* ]]; then
  cp "$app_entitlements" "$arch_dir/CState.entitlements"
  app_entitlements="$arch_dir/CState.entitlements"
fi
if [[ "$profile_rights" == *com.apple.developer.associated-domains* ]]; then
  /usr/libexec/PlistBuddy -c "Add :com.apple.developer.associated-domains array" \
    -c "Add :com.apple.developer.associated-domains:0 string webcredentials:cloud.cstate.app" "$app_entitlements"
fi
# Pushes from cState Cloud need the push right, the same way. Without it the app polls as before.
if [[ "$profile_rights" == *com.apple.developer.aps-environment* ]]; then
  # The value must match the profile: production in a Developer ID profile, development in a development one.
  print -r -- "$profile_rights" > "$arch_dir/profile.plist"
  aps_environment="$(/usr/libexec/PlistBuddy -c "Print :Entitlements:com.apple.developer.aps-environment" "$arch_dir/profile.plist" 2>/dev/null || echo production)"
  /usr/libexec/PlistBuddy -c "Add :com.apple.developer.aps-environment string $aps_environment" "$app_entitlements"
fi
# Site names on the Network page need a system extension. Apple must allow it for both App IDs, and macOS refuses to
# launch an app with a right that its profile does not have. So it goes in only with both profiles.
site_names_dir=""
if [[ -n "$site_names_profile" ]]; then
  app_rights="$(security cms -D -i "$provisioning_profile" 2>/dev/null || true)"
  site_names_rights="$(security cms -D -i "$site_names_profile" 2>/dev/null || true)"
  filter_right=""
  for right in content-filter-provider-systemextension content-filter-provider; do
    if [[ -z "$filter_right" && "$app_rights" == *"<string>$right</string>"* && "$site_names_rights" == *"<string>$right</string>"* ]]; then filter_right="$right"; fi
  done
  if [[ -z "$filter_right" || "$app_rights" != *com.apple.developer.system-extension.install* ]]; then
    echo "CSTATE_SITE_NAMES_PROFILE is set, but the two profiles do not allow a network content filter in a system extension."
    exit 1
  fi
  site_names_id=com.uncascade.cstate.macos.sitenames
  site_names_dir="$app_dir/Contents/Library/SystemExtensions/$site_names_id.systemextension"
  mkdir -p "$site_names_dir/Contents/MacOS"
  for arch in arm64 x86_64; do
    xcrun swiftc -O -module-name cStateSiteNames -target "$arch-apple-macos13.0" -lbsm \
      "$script_dir/Sources/CStateSiteNames/"*.swift "$script_dir/Sources/CState/SiteNameProtocol.swift" \
      -o "$arch_dir/cStateSiteNames-$arch"
  done
  xcrun lipo -create "$arch_dir/cStateSiteNames-arm64" "$arch_dir/cStateSiteNames-x86_64" -output "$site_names_dir/Contents/MacOS/$site_names_id"
  cp "$script_dir/Config/Direct/SiteNames-Info.plist" "$site_names_dir/Contents/Info.plist"
  /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $app_version" -c "Set :CFBundleVersion $app_build" "$site_names_dir/Contents/Info.plist"
  cp "$site_names_profile" "$site_names_dir/Contents/embedded.provisionprofile"
  site_names_entitlements="$arch_dir/SiteNames.entitlements"
  cp "$script_dir/Config/Direct/SiteNames.entitlements" "$site_names_entitlements"
  if [[ "$app_entitlements" != "$arch_dir/CState.entitlements" ]]; then
    cp "$app_entitlements" "$arch_dir/CState.entitlements"
    app_entitlements="$arch_dir/CState.entitlements"
  fi
  for file in "$app_entitlements" "$site_names_entitlements"; do
    /usr/libexec/PlistBuddy -c "Add :com.apple.developer.networking.networkextension array" \
      -c "Add :com.apple.developer.networking.networkextension:0 string $filter_right" "$file"
  done
  /usr/libexec/PlistBuddy -c "Add :com.apple.developer.system-extension.install bool true" "$app_entitlements"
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
if [[ -f "$monitor_executable" ]]; then
  monitor_sign_arguments=(--force --options runtime --identifier app.cstate.monitor --sign "$signing_identity")
  if [[ "$signing_identity" != "-" ]]; then
    monitor_sign_arguments+=(--timestamp)
  fi
  codesign "${monitor_sign_arguments[@]}" "$monitor_executable"
fi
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
if [[ -n "$site_names_dir" ]]; then
  site_names_sign_arguments=(--force --options runtime --identifier "$site_names_id" --entitlements "$site_names_entitlements" --sign "$signing_identity")
  if [[ "$signing_identity" != "-" ]]; then
    site_names_sign_arguments+=(--timestamp)
  fi
  codesign "${site_names_sign_arguments[@]}" "$site_names_dir"
fi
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
