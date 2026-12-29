#!/bin/zsh
set -euo pipefail

script_dir="${0:A:h}"
source_app="${CSTATE_INSTALL_APP:-$script_dir/build/cState.app}"
install_dir="${CSTATE_INSTALL_DIR:-/Applications}"
target_app="$install_dir/cState.app"
mode="${1:---check}"

case "$mode" in
  --check|--install|--replace)
    ;;
  *)
    echo "Usage: ./install-local.sh [--check|--install|--replace]"
    exit 64
    ;;
esac

if [[ ! -d "$source_app" \
   || ! -x "$source_app/Contents/MacOS/CState" ]]; then
  echo "cState app not found: $source_app"
  exit 1
fi

sleep_disabled="$(
  /usr/bin/pmset -g \
    | /usr/bin/awk \
        '$1 == "SleepDisabled" && !found { print $2; found = 1 }
         END { if (!found) exit 1 }'
)"
if [[ "$sleep_disabled" != "0" ]]; then
  echo "Refusing installation: macOS normal sleep is not verified."
  echo "Expected pmset to report SleepDisabled 0."
  exit 1
fi

CSTATE_DIRECT_APP="$source_app" \
CSTATE_REQUIRE_DISTRIBUTION_SIGNATURE=1 \
  "$script_dir/test-direct.sh"

if /usr/bin/pgrep -x CState >/dev/null 2>&1; then
  echo "Quit cState before installing or replacing it."
  exit 1
fi

if /bin/launchctl print \
    system/com.uncascade.cstate.macos.fanhelper \
    >/dev/null 2>&1; then
  # The helper is a root service that outlives the app. It gives the fans back to macOS when the app quits,
  # and its loaded copy keeps running after the file is replaced.
  echo "Note: the Cooling Helper stays installed. If this version changes it, restart the Mac to load the new one."
fi

if [[ "$mode" == "--check" ]]; then
  echo "cState is ready for a safe local install."
  exit 0
fi

if [[ ! -d "$install_dir" || ! -w "$install_dir" ]]; then
  echo "Install directory is not writable: $install_dir"
  echo "This script never invokes sudo."
  exit 1
fi

if [[ -e "$target_app" && "$mode" != "--replace" ]]; then
  echo "cState is already installed."
  echo "Use --replace to replace it. The previous app is deleted after the new one opens."
  exit 1
fi

staging_root="$(
  /usr/bin/mktemp -d "$install_dir/.cstate-install.XXXXXX"
)"
staged_app="$staging_root/cState.app"

cleanup_staging() {
  if [[ -n "${staging_root:-}" \
     && "$staging_root" == "$install_dir"/.cstate-install.* \
     && -d "$staging_root" ]]; then
    /bin/rm -rf -- "$staging_root"
  fi
}

stop_installation() {
  trap - INT TERM
  cleanup_staging
  exit 130
}

trap cleanup_staging EXIT
trap stop_installation INT TERM

/usr/bin/ditto "$source_app" "$staged_app"
/usr/bin/codesign --verify --deep --strict --verbose=4 "$staged_app"

backup_app=""
if [[ -e "$target_app" ]]; then
  timestamp="$(/bin/date -u +%Y%m%dT%H%M%SZ)"
  backup_app="$install_dir/cState.backup.$timestamp.$$.app"
  /bin/mv "$target_app" "$backup_app"
fi

if ! /bin/mv "$staged_app" "$target_app"; then
  if [[ -n "$backup_app" && -e "$backup_app" ]]; then
    if ! /bin/mv "$backup_app" "$target_app"; then
      echo "Installation failed and the previous app could not be restored."
      echo "Previous app remains at: $backup_app"
      exit 1
    fi
    echo "Installation failed; the previous app was restored."
  else
    echo "Installation failed; no app was installed."
  fi
  exit 1
fi

if ! /usr/bin/codesign \
    --verify --deep --strict --verbose=4 "$target_app"; then
  if ! /bin/mv "$target_app" "$staged_app"; then
    echo "Installed copy failed verification and remains at: $target_app"
    if [[ -n "$backup_app" && -e "$backup_app" ]]; then
      echo "Previous app remains at: $backup_app"
    fi
    exit 1
  fi
  if [[ -n "$backup_app" && -e "$backup_app" ]] \
     && ! /bin/mv "$backup_app" "$target_app"; then
    echo "Installed copy failed verification and was moved aside."
    echo "Previous app could not be restored and remains at: $backup_app"
    exit 1
  fi
  if [[ -n "$backup_app" ]]; then
    echo "Installed copy failed verification; the previous app was restored."
  else
    echo "Installed copy failed verification; no app was installed."
  fi
  exit 1
fi

echo "Installed: $target_app"
if [[ -z "$backup_app" ]]; then
  echo "cState was not launched automatically."
  exit 0
fi

# The previous app is deleted only after the new one opens and keeps running for 10 seconds.
opened_seconds=0
if /usr/bin/open "$target_app"; then
  for _ in {1..30}; do
    /bin/sleep 1
    if /usr/bin/pgrep -f "^$target_app/Contents/MacOS/CState" >/dev/null 2>&1; then
      opened_seconds=$((opened_seconds + 1))
      [[ "$opened_seconds" -ge 10 ]] && break
    else
      opened_seconds=0
    fi
  done
fi

if [[ "$opened_seconds" -lt 10 ]]; then
  echo "The new cState did not open and keep running."
  echo "Previous app kept at: $backup_app"
  exit 1
fi

if [[ "$backup_app" == "$install_dir"/cState.backup.*.app && -d "$backup_app" ]]; then
  if ! /bin/rm -rf -- "$backup_app"; then
    echo "cState is open, but the previous app could not be deleted: $backup_app"
    exit 1
  fi
fi
echo "cState is open. The previous app was deleted."
