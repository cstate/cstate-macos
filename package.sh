#!/bin/zsh
set -euo pipefail

script_dir="${0:A:h}"
build_dir="${CSTATE_BUILD_DIR:-$script_dir/build}"
dist_dir="$script_dir/dist"
archive="$dist_dir/cState.zip"
signing_identity="${CSTATE_SIGNING_IDENTITY:--}"
notary_profile="${CSTATE_NOTARY_PROFILE:-}"
require_distribution_signature="${CSTATE_REQUIRE_DISTRIBUTION_SIGNATURE:-0}"

if [[ "$require_distribution_signature" == "1" ]]; then
  if [[ "$signing_identity" == "-" || -z "$notary_profile" ]]; then
    echo "Distribution packaging requires CSTATE_SIGNING_IDENTITY and CSTATE_NOTARY_PROFILE."
    echo "Configure the Developer ID certificate and a notarytool keychain profile before publishing a release."
    exit 1
  fi
fi

"$script_dir/build.sh"
mkdir -p "$dist_dir"

create_archive() {
  rm -f "$archive"
  ditto -c -k --sequesterRsrc --keepParent \
    "$build_dir/cState.app" \
    "$archive"
}

create_archive

if [[ -n "$notary_profile" ]]; then
  if [[ "$signing_identity" == "-" ]]; then
    echo "Notarization requires CSTATE_SIGNING_IDENTITY."
    exit 1
  fi

  xcrun notarytool submit \
    "$archive" \
    --keychain-profile "$notary_profile" \
    --wait
  xcrun stapler staple "$build_dir/cState.app"
  xcrun stapler validate "$build_dir/cState.app"
  create_archive

  CSTATE_DIRECT_APP="$build_dir/cState.app" \
  CSTATE_REQUIRE_DISTRIBUTION_SIGNATURE=1 \
    "$script_dir/test-direct.sh"
elif [[ "$signing_identity" != "-" ]]; then
  echo "Warning: the signed archive is not notarized; set CSTATE_NOTARY_PROFILE."
fi

echo "$archive"
