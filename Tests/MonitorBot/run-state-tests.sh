#!/bin/zsh
set -euo pipefail
repo_dir="${0:A:h:h:h}"
build_dir="${CSTATE_NATIVE_TEST_OUTPUT:-$repo_dir/build/monitorbot-tests}"
mkdir -p "$build_dir"
# Every app source except the entry point, as in test.sh.
app_sources=("$repo_dir"/Sources/CState/*.swift "$repo_dir"/Sources/CStateUI/*.swift "$repo_dir"/Sources/CStatePowerProtocol/*.swift "$repo_dir"/Sources/CStateFanProtocol/*.swift "$repo_dir/Sources/Shared/CompanionLiveActivityModels.swift" "$repo_dir/Sources/Shared/SharedContextIntake.swift")
app_sources=("${(@)app_sources:#*/main.swift}")
xcrun swiftc -parse-as-library -lsqlite3 \
  "${app_sources[@]}" \
  "$repo_dir/Tests/MonitorBot/StateTransitionAcceptance.swift" \
  -o "$build_dir/state-transition-acceptance"
"$build_dir/state-transition-acceptance"
