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
  "$script_dir/Sources/CState/AgentTracker.swift" \
  "$script_dir/Sources/CState/AppDistribution.swift" \
  "$script_dir/Sources/CState/AppLinks.swift" \
  "$script_dir/Sources/CState/MonitorBotClient.swift" \
  "$script_dir/Sources/CState/MonitorBotView.swift" \
  "$script_dir/Sources/CState/CStateNavigationSupport.swift" \
  "$script_dir/Sources/CState/MonitorBotIncidentEditor.swift" \
  "$script_dir/Sources/CState/MonitorBotIncidents.swift" \
  "$script_dir/Sources/CState/AwakeSession.swift" \
  "$script_dir/Sources/CState/CodexSessionTracker.swift" \
  "$script_dir/Sources/CState/OperatorModels.swift" \
  "$script_dir/Sources/CState/RemoteWorkProjection.swift" \
  "$script_dir/Sources/CState/RemoteWorkAttention.swift" \
  "$script_dir/Sources/CState/CodexOperatorAdapter.swift" \
  "$script_dir/Sources/CState/CodexThreadMirrorAdapter.swift" \
  "$script_dir/Sources/CState/CodexThreadSectionController.swift" \
  "$script_dir/Sources/CState/HermesOperatorAdapter.swift" \
  "$script_dir/Sources/CState/OperatorStore.swift" \
  "$script_dir/Sources/CState/OperatorSkillIndexer.swift" \
  "$script_dir/Sources/CState/OperatorCoordinator.swift" \
  "$script_dir/Sources/CState/HermesSessionTracker.swift" \
  "$script_dir/Sources/CState/CoolingProfile.swift" \
  "$script_dir/Sources/CState/CoolingPolicy.swift" \
  "$script_dir/Sources/CState/CoolingTelemetry.swift" \
  "$script_dir/Sources/CState/CoolingDiagnostics.swift" \
  "$script_dir/Sources/CState/InsightsModels.swift" \
  "$script_dir/Sources/CState/EnergyTelemetry.swift" \
  "$script_dir/Sources/CState/HistoryStore.swift" \
  "$script_dir/Sources/CState/InsightsRecorder.swift" \
  "$script_dir/Sources/CState/InsightsWindowController.swift" \
  "$script_dir/Sources/CState/CompanionProtocol.swift" \
  "$script_dir/Sources/Shared/CompanionLiveActivityModels.swift" \
  "$script_dir/Sources/CState/CompanionLiveActivityProjection.swift" \
  "$script_dir/Sources/CState/SystemLoadSampler.swift" \
  "$script_dir/Sources/CState/CompanionMachineFingerprint.swift" \
  "$script_dir/Sources/CState/CompanionOperatorModels.swift" \
  "$script_dir/Sources/CState/CompanionOperatorProjection.swift" \
  "$script_dir/Sources/CState/CompanionOperatorRequestHandler.swift" \
  "$script_dir/Sources/CState/LocalPreviewSecurity.swift" \
  "$script_dir/Sources/CState/LocalPreviewEndpoint.swift" \
  "$script_dir/Sources/CState/NetworkAvailabilityMonitor.swift" \
  "$script_dir/Sources/CState/CompanionContextTransferHistory.swift" \
  "$script_dir/Sources/CState/RemoteArtifactDownloadStore.swift" \
  "$script_dir/Sources/CState/RemoteContextInbox.swift" \
  "$script_dir/Sources/Shared/SharedContextIntake.swift" \
  "$script_dir/Sources/Shared/CompanionWidgetShared.swift" \
  "$script_dir/Sources/CState/CompanionCloudStore.swift" \
  "$script_dir/Sources/CState/CompanionMacBridge.swift" \
  "$script_dir/Sources/CState/CoolingCoordinator.swift" \
  "$script_dir/Sources/CState/DisplayPowerController.swift" \
  "$script_dir/Sources/CState/PowerAssertionController.swift" \
  "$script_dir/Sources/CState/PowerHelperClient.swift" \
  "$script_dir/Sources/CStatePowerProtocol/PowerHelperProtocol.swift" \
  "$script_dir/Sources/CStatePowerHelper/PowerLeaseManager.swift" \
  "$script_dir/Sources/CStatePowerHelper/SystemSleepBackend.swift" \
  "$script_dir/Sources/CStatePowerHelper/PowerClientValidator.swift" \
  "$script_dir/Sources/CStatePowerHelper/PowerHelperService.swift" \
  "$script_dir/Tests/PowerHelperTests.swift" \
  "$script_dir/Sources/CState/CStatePreferences.swift" \
  "$script_dir/Sources/CState/StatusBarAppearance.swift" \
  "$script_dir/Sources/CState/ProcessInfoThermalMonitor.swift" \
  "$script_dir/Sources/CState/FanHelperClient.swift" \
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
