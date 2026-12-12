#!/bin/zsh
set -euo pipefail
repo_dir="${0:A:h:h:h}"
output_dir="${CSTATE_DEVICE_TEST_OUTPUT:-$repo_dir/build/device-tests}"
mkdir -p "$output_dir"
xcrun swiftc -parse-as-library "$repo_dir/Sources/CState/CStateDeviceHealth.swift" "$repo_dir/Tests/Devices/DeviceHealthTests.swift" -o "$output_dir/device-health-tests"
"$output_dir/device-health-tests"
