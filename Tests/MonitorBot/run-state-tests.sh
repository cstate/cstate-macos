#!/bin/zsh
set -euo pipefail
repo_dir="${0:A:h:h:h}"
build_dir="${CSTATE_NATIVE_TEST_OUTPUT:-$repo_dir/build/monitorbot-tests}"
mkdir -p "$build_dir"
xcrun swiftc -parse-as-library \
  "$repo_dir/Sources/CState/MonitorBotClient.swift" \
  "$repo_dir/Sources/CState/MonitorBotView.swift" \
  "$repo_dir/Sources/CState/CStateNavigationSupport.swift" \
  "$repo_dir/Sources/CState/MonitorBotIncidentEditor.swift" \
  "$repo_dir/Sources/CState/MonitorBotIncidents.swift" \
  "$repo_dir/Tests/MonitorBot/StateTransitionAcceptance.swift" \
  -o "$build_dir/state-transition-acceptance"
"$build_dir/state-transition-acceptance"
