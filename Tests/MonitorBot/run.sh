#!/bin/zsh
set -euo pipefail
repo_dir="${0:A:h:h:h}"
build_dir="${CSTATE_NATIVE_TEST_OUTPUT:-$repo_dir/build/monitorbot-tests}"
mkdir -p "$build_dir"
# Every app source except the entry point, as in test.sh.
app_sources=("$repo_dir"/Sources/CState/*.swift "$repo_dir"/Sources/CStateUI/*.swift "$repo_dir"/Sources/CStatePowerProtocol/*.swift "$repo_dir"/Sources/CStateFanProtocol/*.swift "$repo_dir/Sources/Shared/CompanionLiveActivityModels.swift" "$repo_dir/Sources/Shared/SharedContextIntake.swift")
app_sources=("${(@)app_sources:#*/main.swift}")
/bin/zsh "$repo_dir/Tests/MonitorBot/run-state-tests.sh"
xcrun swiftc -parse-as-library -lsqlite3 "${app_sources[@]}" "$repo_dir/Tests/MonitorBot/ClientAcceptance.swift" -o "$build_dir/client-acceptance"
CSTATE_NATIVE_TEST_BINARY="$build_dir/client-acceptance" node "${CSTATE_MONITORBOT_ROOT:-$repo_dir/../monitorbot}/scripts/native-client-acceptance.mjs"

xcrun swiftc -parse-as-library -lsqlite3 "${app_sources[@]}" "$repo_dir/Tests/MonitorBot/ViewModelAcceptance.swift" -o "$build_dir/view-model-acceptance"
node "$repo_dir/Tests/MonitorBot/view-model-fixture.mjs" "$build_dir/view-model-acceptance"

xcrun swiftc -parse-as-library -lsqlite3 "${app_sources[@]}" "$repo_dir/Tests/MonitorBot/IncidentDraftAcceptance.swift" -o "$build_dir/incident-draft-acceptance"
"$build_dir/incident-draft-acceptance"

xcrun swiftc -parse-as-library -lsqlite3 "${app_sources[@]}" "$repo_dir/Tests/MonitorBot/MenuSummaryAcceptance.swift" -o "$build_dir/menu-summary-acceptance"
"$build_dir/menu-summary-acceptance"

xcrun swiftc -parse-as-library -lsqlite3 "${app_sources[@]}" "$repo_dir/Tests/MonitorBot/NavigationAcceptance.swift" -o "$build_dir/navigation-acceptance"
"$build_dir/navigation-acceptance"
