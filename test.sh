#!/bin/zsh
set -euo pipefail

script_dir="${0:A:h}"
test_dir="$script_dir/build/tests"
test_binary="$test_dir/AgentTrackerTests"
install_script="$script_dir/install-local.sh"
module_cache_dir="${CLANG_MODULE_CACHE_PATH:-$test_dir/module-cache}"
export CLANG_MODULE_CACHE_PATH="$module_cache_dir"

mkdir -p "$test_dir" "$module_cache_dir"
CSTATE_DEVICE_TEST_OUTPUT="${CSTATE_DEVICE_TEST_OUTPUT:-$test_dir/devices}" /bin/zsh "$script_dir/Tests/Devices/run.sh"

/bin/zsh -n "$install_script"
/bin/zsh -n "$script_dir/verify-distribution.sh"
for fragment in \
  'SleepDisabled" && !found { print $2' \
  'CSTATE_REQUIRE_DISTRIBUTION_SIGNATURE=1' \
  'pgrep -x CState' \
  'system/com.uncascade.cstate.macos.fanhelper' \
  'Use --replace' \
  'cState.backup.'; do
  if ! /usr/bin/grep -Fq "$fragment" "$install_script"; then
    echo "Safe installer is missing guard: $fragment"
    exit 1
  fi
done
if /usr/bin/grep -Eq \
  '(^|[[:space:]])(/usr/bin/)?sudo([[:space:]]|$)' \
  "$install_script"; then
  echo "Safe installer must not invoke sudo."
  exit 1
fi

"$script_dir/verify-distribution.sh"

# Every app source except the entry point, so a new file needs no change here.
app_sources=("$script_dir"/Sources/CState/*.swift "$script_dir"/Sources/CStateUI/*.swift)
app_sources=("${(@)app_sources:#*/main.swift}")

xcrun swiftc \
  -parse-as-library \
  -framework AppKit \
  -framework IOKit \
  -framework SwiftUI \
  -framework Charts \
  -framework CloudKit \
  -framework Network \
  -framework Security \
  -lsqlite3 \
  "${app_sources[@]}" \
  "$script_dir/Sources/Shared/CompanionLiveActivityModels.swift" \
  "$script_dir/Sources/Shared/SharedContextIntake.swift" \
  "$script_dir/Sources/Shared/CompanionWidgetShared.swift" \
  "$script_dir/Sources/CStatePowerProtocol/PowerHelperProtocol.swift" \
  "$script_dir/Sources/CStatePowerHelper/PowerLeaseManager.swift" \
  "$script_dir/Sources/CStatePowerHelper/SystemSleepBackend.swift" \
  "$script_dir/Sources/CStatePowerHelper/PowerClientValidator.swift" \
  "$script_dir/Sources/CStatePowerHelper/PowerHelperService.swift" \
  "$script_dir/Tests/PowerHelperTests.swift" \
  "$script_dir/Sources/CStateFanProtocol/FanHelperMessages.swift" \
  "$script_dir/Sources/CStateFanHelper/FanHardwareFixture.swift" \
  "$script_dir/Sources/CStateFanHelper/FanHardwareControlling.swift" \
  "$script_dir/Sources/CStateFanHelper/FanHardwareController.swift" \
  "$script_dir/Sources/CStateFanHelper/FanClientValidator.swift" \
  "$script_dir/Sources/CStateFanHelper/FanHelperService.swift" \
  "$script_dir/Sources/CStateFanHelper/FanLeaseManager.swift" \
  "$script_dir/Sources/CStateFanHelper/FanLeaseWatchdog.swift" \
  "$script_dir/Sources/CStateFanHelper/ExternalFanControllerDetector.swift" \
  "$script_dir/Sources/CStateFanHelper/SystemPowerObserver.swift" \
  "$script_dir/Sources/CStateFanHelper/SMCConnection.swift" \
  "$script_dir/Sources/CStateFanHelper/TemperatureMonitor.swift" \
  "$script_dir/Tests/AgentTrackerTests.swift" \
  "$script_dir/Tests/OperatorAdapterTests.swift" \
  "$script_dir/Tests/CompanionOperatorTests.swift" \
  "$script_dir/Tests/RemoteWorkProjectionTests.swift" \
  "$script_dir/Tests/RemoteWorkAttentionTests.swift" \
  "$script_dir/Tests/CodexThreadMirrorAdapterTests.swift" \
  "$script_dir/Tests/CoolingPolicyTests.swift" \
  "$script_dir/Tests/FanHardwareFixtureTests.swift" \
  "$script_dir/Tests/FanHardwareControllerTests.swift" \
  "$script_dir/Tests/FanLeaseManagerTests.swift" \
  "$script_dir/Tests/FanHelperSecurityTests.swift" \
  "$script_dir/Tests/CoolingCoordinatorTests.swift" \
  "$script_dir/Tests/CoolingDiagnosticsTests.swift" \
  "$script_dir/Tests/InsightsHistoryTests.swift" \
  "$script_dir/Tests/CompanionProtocolTests.swift" \
  "$script_dir/Tests/CompanionLiveActivityTests.swift" \
  "$script_dir/Tests/LocalPreviewSecurityTests.swift" \
  "$script_dir/Tests/LocalPreviewEndpointTests.swift" \
  "$script_dir/Tests/RemoteContextInboxTests.swift" \
  "$script_dir/Tests/RemoteArtifactDownloadStoreTests.swift" \
  "$script_dir/Tests/SharedContextIntakeTests.swift" \
  "$script_dir/Tests/CompanionMacBridgeTests.swift" \
  -o "$test_binary"

"$test_binary"
