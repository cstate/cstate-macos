#!/bin/zsh
# Builds cState Remote.app, the helper that shows this Mac on the phone (Sources/CStateRemote), with cstate-display inside.
# build.sh calls it. Alone, it makes a test build for this kind of Mac in build/remote-test, with --test-pattern and the
# other switches of REMOTE_TESTS.
#   ./build-remote.sh                      the test build
#   ./build-remote.sh <folder> arm64 …     the real one, for the architectures that follow
set -euo pipefail
script_dir="${0:A:h}"
if [[ $# -gt 0 ]]; then
  target_dir="$1"; shift
  archs=("$@")
  flags=(-O -whole-module-optimization)
else
  target_dir="$script_dir/build/remote-test"
  archs=("$(uname -m)")
  flags=(-Onone -D REMOTE_TESTS)
fi
signing_identity="${CSTATE_SIGNING_IDENTITY:--}"
app="$target_dir/cState Remote.app"
build_dir="${CSTATE_BUILD_DIR:-$script_dir/build}"
work_dir="$build_dir/remote-arch"
export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-$build_dir/module-cache}"
rm -rf "$app" "$work_dir"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$work_dir" "$CLANG_MODULE_CACHE_PATH"

remotes=() displays=()
for arch in "${archs[@]}"; do
  xcrun swiftc "${flags[@]}" -parse-as-library -module-name cStateRemote -target "$arch-apple-macos13.0" \
    -framework ScreenCaptureKit -framework VideoToolbox -framework LocalAuthentication \
    "$script_dir/Sources/CStateRemote/"*.swift -o "$work_dir/remote-$arch"
  xcrun swiftc -O -module-name cstate_display -target "$arch-apple-macos13.0" "$script_dir/Sources/CStateDisplay/main.swift" -o "$work_dir/display-$arch"
  remotes+=("$work_dir/remote-$arch"); displays+=("$work_dir/display-$arch")
done
xcrun lipo -create "${remotes[@]}" -output "$app/Contents/MacOS/cState Remote"
xcrun lipo -create "${displays[@]}" -output "$app/Contents/Resources/cstate-display"
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$script_dir/Info.plist")"
build="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$script_dir/Info.plist")"
sed -e "s/\$(MARKETING_VERSION)/$version/" -e "s/\$(CURRENT_PROJECT_VERSION)/$build/" "$script_dir/Config/Remote/Info.plist" > "$app/Contents/Info.plist"
# Inside cState.app it has the same icon.
icon="$target_dir/../Resources/AppIcon.icns"
[[ ! -f "$icon" ]] || cp "$icon" "$app/Contents/Resources/"

xattr -cr "$app"
sign=(--force --options runtime --sign "$signing_identity")
[[ "$signing_identity" == "-" ]] || sign+=(--timestamp)
codesign "${sign[@]}" --identifier com.uncascade.cstate.macos.display "$app/Contents/Resources/cstate-display"
codesign "${sign[@]}" --identifier com.uncascade.cstate.macos.remote --entitlements "$script_dir/Config/Remote/Remote.entitlements" "$app"
rm -rf "$work_dir"
