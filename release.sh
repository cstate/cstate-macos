#!/bin/zsh
# Makes a cState release for direct download: build, Developer ID signature, Apple notarization, zip.
# ./release.sh            makes dist/cState.zip
# ./release.sh --install  also puts the app in /Applications and opens it
#
# It builds the last commit of cstate-macos and cstate-ios, never the working tree, so unfinished edits of
# other sessions stay out. The cstate command and the monitor come from ../cstate-cli and ../monitorbot as they are.
#
# One-time setup on a Mac (already done on Mantas's Mac on 2026-12-24):
#   - the "Developer ID Application: Uncascade, MB (C43F5MKJF2)" certificate and its key in the login keychain
#   - the profile at ~/Git/cState_Mac_Developer_ID.provisionprofile (push, iCloud, passkeys)
#   - the notary login: xcrun notarytool store-credentials cstate --team-id C43F5MKJF2
set -euo pipefail

script_dir="${0:A:h}"
workspace="${script_dir:h}"
install=0
case "${1:-}" in
  --install) install=1 ;;
  "") ;;
  *) echo "Usage: ./release.sh [--install]"; exit 2 ;;
esac

export CSTATE_SIGNING_IDENTITY="${CSTATE_SIGNING_IDENTITY:-Developer ID Application: Uncascade, MB (C43F5MKJF2)}"
export CSTATE_PROVISIONING_PROFILE="${CSTATE_PROVISIONING_PROFILE:-$HOME/Git/cState_Mac_Developer_ID.provisionprofile}"
export CSTATE_NOTARY_PROFILE="${CSTATE_NOTARY_PROFILE:-cstate}"
export CSTATE_REQUIRE_DISTRIBUTION_SIGNATURE=1
export CSTATE_BUILD_DIR="$script_dir/build/release"

# Stop before a long build when a piece of the setup is missing.
if ! security find-identity -v -p codesigning | grep -qF "\"$CSTATE_SIGNING_IDENTITY\""; then
  echo "The signing certificate \"$CSTATE_SIGNING_IDENTITY\" is not in the keychain."
  exit 1
fi
if [[ ! -f "$CSTATE_PROVISIONING_PROFILE" ]]; then
  echo "The provisioning profile is not at $CSTATE_PROVISIONING_PROFILE."
  exit 1
fi
if [[ "$(security cms -D -i "$CSTATE_PROVISIONING_PROFILE" 2>/dev/null)" != *"<string>C43F5MKJF2.com.uncascade.cstate.macos</string>"* ]]; then
  echo "The provisioning profile is not for com.uncascade.cstate.macos."
  exit 1
fi
if ! xcrun notarytool history --keychain-profile "$CSTATE_NOTARY_PROFILE" >/dev/null 2>&1; then
  echo "The notary login \"$CSTATE_NOTARY_PROFILE\" is missing or Apple refused it. Run once:"
  echo "  xcrun notarytool store-credentials $CSTATE_NOTARY_PROFILE --team-id C43F5MKJF2"
  exit 1
fi

# A clean copy of the last commits. The Mac sources link into ../cstate-ios, so both go in, side by side.
snapshot="$script_dir/tmp/release"
[[ "$snapshot" == */cstate-macos/tmp/release ]] || { echo "Unexpected snapshot path $snapshot"; exit 1; }
rm -rf "$snapshot"
mkdir -p "$snapshot/cstate-macos" "$snapshot/cstate-ios"
git -C "$script_dir" archive HEAD | tar -x -C "$snapshot/cstate-macos"
git -C "$workspace/cstate-ios" archive HEAD | tar -x -C "$snapshot/cstate-ios"
ln -s ../../../cstate-cli "$snapshot/cstate-cli"
ln -s ../../../monitorbot "$snapshot/monitorbot"
mac_commit="$(git -C "$script_dir" rev-parse --short HEAD)"
ios_commit="$(git -C "$workspace/cstate-ios" rev-parse --short HEAD)"
print -l "$mac_commit" "$ios_commit" > "$snapshot/commit"
echo "Building cstate-macos $mac_commit with cstate-ios $ios_commit"

# Build, sign, notarize, staple and check. package.sh stops at the first failure.
"$snapshot/cstate-macos/package.sh" 2>&1 | tee "$snapshot/package.log"

app="$CSTATE_BUILD_DIR/cState.app"
spctl --assess --type execute -vv "$app" 2>&1 | grep -q "source=Notarized Developer ID" || {
  echo "macOS does not accept $app as notarized."
  exit 1
}
mkdir -p "$script_dir/dist"
cp "$snapshot/cstate-macos/dist/cState.zip" "$script_dir/dist/cState.zip"
version="$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")"
echo "cState $version is signed and notarized: $script_dir/dist/cState.zip"

if (( install )); then
  if pgrep -x cState >/dev/null; then
    killall cState || true
    for _ in {1..20}; do pgrep -x cState >/dev/null || break; sleep 0.5; done
  fi
  rm -rf /Applications/cState.app
  ditto "$app" /Applications/cState.app
  open /Applications/cState.app
  echo "Installed in /Applications and opened."
fi
