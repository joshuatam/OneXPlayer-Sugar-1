#!/usr/bin/env bash
# Leave one HAAK in the drawer.
#
# com.blingame.haak.onesugar is the game. local.onexsugar.haak is a shortcut
# stub with the same label, so the drawer lists HAAK twice. This removes the
# stub. The game stays installed.

set -euo pipefail

ADB="${ADB:-$(command -v adb || true)}"
if [[ -z "${ADB}" && -x /usr/bin/adb ]]; then
  ADB=/usr/bin/adb
fi
if [[ -z "${ADB}" ]]; then
  echo "adb not found. Set ADB= or install platform-tools." >&2
  exit 1
fi

pkg=local.onexsugar.haak
real=0
"${ADB}" shell pm path com.blingame.haak.onesugar >/dev/null 2>&1 && real=1
if "${ADB}" shell pm path "${pkg}" >/dev/null 2>&1; then
  # Never remove the stub when the game is missing, and do nothing when
  # neither is installed (a clean Lineage install has neither).
  if [[ "${real}" -eq 0 ]]; then
    echo "com.blingame.haak.onesugar is not installed. Install the HAAK apk. Do not install the shortcut stub." >&2
    exit 1
  fi
  "${ADB}" uninstall "${pkg}"
  echo "Removed ${pkg}."
else
  echo "${pkg} is not installed."
fi

if [[ "${real}" -eq 1 ]]; then
  echo "com.blingame.haak.onesugar is still installed."
fi
