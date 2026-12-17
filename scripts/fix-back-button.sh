#!/usr/bin/env bash
# Make the Sugar 1 back button act as Android BACK.
#
# The button is part of the built-in gamepad's USB keyboard interface
# (1a86:fe00) and reports HID usage 0x6c, which the kernel delivers as Linux
# KEY_F17 (187). The stock Generic.kl maps 187 to F17 (Android keycode 330),
# which the framework does not handle as back, so the button does nothing.
#
# This installs a systemless keylayout for that vendor/product. It starts
# from the device's own Generic.kl and changes only the key 187 line to BACK,
# so every other gamepad keyboard key keeps its mapping. Root is required and
# the new layout is read on the next boot.
#
# Usage:
#   scripts/fix-back-button.sh           install
#   scripts/fix-back-button.sh --check   report state, change nothing
#   scripts/fix-back-button.sh --remove  remove the module

set -euo pipefail

mode=install
case "${1:-}" in
  --check) mode=check ;;
  --remove) mode=remove ;;
  -h|--help) sed -n '2,17p' "$0"; exit 0 ;;
  "") ;;
  *) echo "Unknown option: $1" >&2; exit 2 ;;
esac
[[ "$#" -le 1 ]] || { echo "One option only." >&2; exit 2; }

ADB="${ADB:-$(command -v adb || true)}"
if [[ -z "${ADB}" && -x /usr/bin/adb ]]; then
  ADB=/usr/bin/adb
fi
if [[ -z "${ADB}" ]]; then
  echo "adb not found. Set ADB= or install platform-tools." >&2
  exit 1
fi
if ! "${ADB}" get-state >/dev/null 2>&1; then
  echo "No adb device in the 'device' state." >&2
  exit 1
fi

mod=sugar-back-button
moddir=/data/adb/modules/${mod}
stage=/data/adb/sugar-back-button-stage
kl=Vendor_1a86_Product_fe00.kl

root="$("${ADB}" shell su -c id 2>/dev/null | tr -d '\r' || true)"
if [[ "${root}" != *"uid=0(root)"* ]]; then
  echo "Shell is not root. Grant com.android.shell in Magisk Superuser, then run this again." >&2
  exit 1
fi

if [[ "${mode}" == "check" ]]; then
  if "${ADB}" shell "su -c 'test -d ${moddir}'" >/dev/null 2>&1; then
    echo "module   ${mod} present (${moddir})"
    if "${ADB}" shell "su -c 'grep -qE \"^key[[:space:]]+187[[:space:]]+BACK\" ${moddir}/system/product/usr/keylayout/${kl}'" >/dev/null 2>&1; then
      echo "keylayout ${kl} maps key 187 to BACK"
    else
      echo "keylayout ${kl} is missing or does not map key 187 to BACK"
    fi
  else
    echo "module   ${mod} absent"
  fi
  live="$("${ADB}" shell "su -c 'dumpsys input'" 2>/dev/null | tr -d '\r' | grep -c "${kl}" || true)"
  if [[ "${live}" -gt 0 ]]; then
    echo "live     ${kl} is loaded by ${live} input device(s)"
  else
    echo "live     ${kl} is not loaded yet (reboot to apply)"
  fi
  exit 0
fi

if [[ "${mode}" == "remove" ]]; then
  "${ADB}" shell "su -c 'rm -rf ${moddir} ${stage}'"
  echo "Removed ${moddir}. Reboot to go back to the stock F17 mapping."
  exit 0
fi

work="$(mktemp -d)"
trap 'rm -rf "${work}"' EXIT

# Start from the device's own Generic.kl so this image's mapping is preserved
# exactly, then change only the F17 line.
"${ADB}" exec-out su -c 'cat /system/usr/keylayout/Generic.kl' > "${work}/Generic.kl"
if [[ ! -s "${work}/Generic.kl" ]]; then
  echo "Could not read /system/usr/keylayout/Generic.kl from the device." >&2
  exit 1
fi
awk '
  $1 == "key" && $2 == "187" && $3 == "F17" { print "key 187   BACK"; n++; next }
  { print }
  END { exit (n == 1) ? 0 : 1 }
' "${work}/Generic.kl" > "${work}/${kl}" || {
  echo "Expected exactly one 'key 187 F17' line in Generic.kl; not installing." >&2
  exit 1
}
if [[ "$(wc -l < "${work}/Generic.kl")" != "$(wc -l < "${work}/${kl}")" ]]; then
  echo "Rewritten keylayout changed the line count; not installing." >&2
  exit 1
fi

cat > "${work}/module.prop" <<'EOF'
id=sugar-back-button
name=Sugar 1 Back Button
version=v1.0
versionCode=1
author=visorcraft
description=Maps the Sugar 1 back button (USB keyboard KEY_F17) to Android BACK.
EOF

# Root owns the staging directory and every file in it, so nothing can be
# swapped between the digest check and the privileged install.
"${ADB}" shell "su -c 'rm -rf ${stage} && mkdir -p ${stage} && chmod 700 ${stage}'"
for file in module.prop "${kl}"; do
  "${ADB}" shell "su -c 'cat > ${stage}/${file}'" < "${work}/${file}"
  want="$(sha256sum "${work}/${file}" | cut -d' ' -f1)"
  got="$("${ADB}" shell "su -c 'sha256sum ${stage}/${file}'" | tr -d '\r' | cut -d' ' -f1)"
  if [[ "${got}" != "${want}" ]]; then
    echo "Staged ${file} does not match the local sha256; not installing." >&2
    "${ADB}" shell "su -c 'rm -rf ${stage}'" >/dev/null 2>&1 || true
    exit 1
  fi
done

"${ADB}" shell "su -c 'rm -rf ${moddir} && mkdir -p ${moddir}/system/product/usr/keylayout && cp ${stage}/module.prop ${moddir}/module.prop && cp ${stage}/${kl} ${moddir}/system/product/usr/keylayout/${kl} && chmod 644 ${moddir}/module.prop ${moddir}/system/product/usr/keylayout/${kl} && rm -rf ${stage}'"
echo "Installed ${moddir} with ${kl} (key 187 -> BACK)."
echo "Reboot to apply: the input stack reads keylayouts at boot."
