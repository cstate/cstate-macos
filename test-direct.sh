#!/bin/zsh
set -euo pipefail

script_dir="${0:A:h}"
build_dir="${CSTATE_DIRECT_TEST_BUILD_DIR:-$script_dir/build/direct-test}"
app_dir="${CSTATE_DIRECT_APP:-$build_dir/cState.app}"
main_executable="$app_dir/Contents/MacOS/CState"
helper_executable="$app_dir/Contents/Resources/CStateFanHelper"
power_executable="$app_dir/Contents/Resources/CStatePowerHelper"
daemon_plist="$app_dir/Contents/Library/LaunchDaemons/com.uncascade.cstate.macos.fanhelper.plist"

if [[ ! -x "$main_executable" || ! -x "$helper_executable" ]]; then
  CSTATE_BUILD_DIR="$build_dir" "$script_dir/build.sh" >/dev/null
fi

test -x "$main_executable"
test -x "$helper_executable"
test -x "$power_executable"
power_plist="$app_dir/Contents/Library/LaunchDaemons/com.uncascade.cstate.macos.powerhelper.plist"
test "$(plutil -extract BundleProgram raw "$power_plist")" = "Contents/Resources/CStatePowerHelper"
test "$(plutil -extract MachServices.com\\.uncascade\\.cstate\\.macos\\.powerhelper raw "$power_plist")" = "true"
power_signature="$(codesign -dvvv "$power_executable" 2>&1)"
grep -q '^Identifier=com.uncascade.cstate.macos.powerhelper$' <<<"$power_signature"
grep -q 'flags=.*runtime' <<<"$power_signature"
power_architectures="$(lipo -archs "$power_executable")"
grep -qw arm64 <<<"$power_architectures"
grep -qw x86_64 <<<"$power_architectures"
test -f "$daemon_plist"
test -f "$app_dir/Contents/Resources/THIRD_PARTY_NOTICES.md"

test "$(plutil -extract CFBundleIdentifier raw "$app_dir/Contents/Info.plist")" = \
  "com.uncascade.cstate.macos"
test "$(plutil -extract BundleProgram raw "$daemon_plist")" = \
  "Contents/Resources/CStateFanHelper"
test "$(plutil -extract MachServices.com\\.uncascade\\.cstate\\.macos\\.fanhelper raw "$daemon_plist")" = \
  "true"

codesign --verify --deep --strict --verbose=4 "$app_dir"

main_signature="$(codesign -dvvv "$app_dir" 2>&1)"
helper_signature="$(codesign -dvvv "$helper_executable" 2>&1)"
grep -q '^Identifier=com.uncascade.cstate.macos$' <<<"$main_signature"
grep -q '^Identifier=com.uncascade.cstate.macos.fanhelper$' <<<"$helper_signature"
grep -q 'flags=.*runtime' <<<"$main_signature"
grep -q 'flags=.*runtime' <<<"$helper_signature"
# Without the sandbox, macOS refuses the helper on a Mac that ever ran a sandboxed cState.
if ! codesign -d --entitlements - --xml "$helper_executable" 2>/dev/null | grep -q 'com.apple.security.app-sandbox'; then
  echo "The cooling helper must be sandboxed."
  exit 1
fi

main_architectures="$(lipo -archs "$main_executable")"
helper_architectures="$(lipo -archs "$helper_executable")"
grep -qw arm64 <<<"$main_architectures"
grep -qw x86_64 <<<"$main_architectures"
grep -qw arm64 <<<"$helper_architectures"
grep -qw x86_64 <<<"$helper_architectures"

main_strings="$(strings -a "$main_executable")"
helper_strings="$(strings -a "$helper_executable")"
power_strings="$(strings -a "$power_executable")"
admin_scripts="$(grep -F 'with administrator privileges' <<<"$main_strings" || true)"
# The skill check (CSSkillCheck) looks for the same words in the files of a skill. It is a pattern, not a script.
skill_check_pattern='\bsudo\s+(?!-n\s+true)[a-z/.]|with administrator privileges'
if grep -Fv 'do shell script "/usr/bin/killall coreaudiod" with administrator' <<<"$admin_scripts" | grep -Fv "$skill_check_pattern" | grep -q .; then
  echo "The only administrator script allowed is the user-started Core Audio restart."
  exit 1
fi
if grep -Eq 'AppleSMC|FNum|F0Tg|Ftst|osascript|/bin/sh' <<<"$power_strings"; then
  echo "The power helper must not contain fan controls or a shell executor."
  exit 1
fi

if ! grep -q 'cState Cooling Diagnostics' <<<"$main_strings"; then
  echo "The direct app is missing its anonymized cooling diagnostic export."
  exit 1
fi

# The Power page reads sensors of the controller. Only the meter may do that, and only with the commands that read (5 and 9).
smc_sources="$(cd "$script_dir/Sources" && grep -lE 'AppleSMC' CState/*.swift CStateUI/*.swift)"
smc_commands="$(grep -oE 'command: [0-9]+' "$script_dir/Sources/CState/MacPowerMeter.swift" | sort -u | tr '\n' ' ')"
if [[ "$smc_sources" != "CState/MacPowerMeter.swift" || "$smc_commands" != "command: 5 command: 9 " ]]; then
  echo "Only MacPowerMeter may use the system controller, and only to read."
  exit 1
fi
if grep -Eq 'FNum|F0Tg|Ftst' <<<"$main_strings"; then
  echo "The ordinary app executable contains privileged SMC implementation strings."
  exit 1
fi

for required_helper_string in AppleSMC FNum Ftst auxiliary-sensors=; do
  if ! grep -q "$required_helper_string" <<<"$helper_strings"; then
    echo "The helper is missing required implementation string: $required_helper_string"
    exit 1
  fi
done

protocol_source="$script_dir/Sources/CStateFanProtocol/FanHelperMessages.swift"
protocol_surface="$(
  sed -n '/@objc protocol FanHelperProtocol/,/^}/p' "$protocol_source"
)"
if grep -Eqi 'forKey|smcKey|targetRPM|rawRPM|priority' <<<"$protocol_surface"; then
  echo "The privileged protocol exposes a raw hardware-control primitive."
  exit 1
fi

if [[ "${CSTATE_REQUIRE_DISTRIBUTION_SIGNATURE:-0}" == "1" ]]; then
  main_team="$(sed -n 's/^TeamIdentifier=//p' <<<"$main_signature")"
  helper_team="$(sed -n 's/^TeamIdentifier=//p' <<<"$helper_signature")"
  test "$main_team" = "C43F5MKJF2"
  test "$helper_team" = "C43F5MKJF2"
  test "$(sed -n 's/^TeamIdentifier=//p' <<<"$power_signature")" = "C43F5MKJF2"
  grep -q '^Authority=Developer ID Application:' <<<"$power_signature"
  ! grep -q 'Signature=adhoc' <<<"$main_signature"
  ! grep -q 'Signature=adhoc' <<<"$helper_signature"
  grep -q '^Authority=Developer ID Application:' <<<"$main_signature"
  grep -q '^Authority=Developer ID Application:' <<<"$helper_signature"
  spctl --assess --type execute --verbose=4 "$app_dir"
  xcrun stapler validate "$app_dir"
fi

echo "CState direct build passed"
