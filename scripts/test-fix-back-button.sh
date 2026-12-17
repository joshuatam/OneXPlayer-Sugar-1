#!/usr/bin/env bash
# Exercise the back-button installer against a synthetic device tree.
# The adb stand-in never contacts a device.

set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "${work}"' EXIT
mkdir -p "${work}/bin" "${work}/device"
out="${work}/output"
commands="${work}/commands"
: > "${commands}"

pass=0
fail=0
ok() { printf 'PASS  %s\n' "$*"; pass=$(( pass + 1 )); }
bad() { printf 'FAIL  %s\n' "$*"; fail=$(( fail + 1 )); }

cat > "${work}/bin/adb" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
printf 'adb %s\n' "$*" >> "${STUB_COMMANDS}"
if [[ "${1:-}" == "get-state" ]]; then
  printf 'device\n'
  exit 0
fi
if [[ "${1:-}" == "exec-out" ]]; then
  command="$*"
  if [[ "${command}" == *"cat /system/usr/keylayout/Generic.kl"* ]]; then
    cat "${STUB_GENERIC}"
    exit 0
  fi
  exit 97
fi
[[ "${1:-}" == "shell" ]] || exit 97
shift
command="$*"
if [[ "${command}" == "su -c id" ]]; then
  if [[ "${STUB_ROOT:-1}" == "1" ]]; then
    printf 'uid=0(root) gid=0(root) groups=0(root)\n'
  else
    printf 'uid=2000(shell) gid=2000(shell)\n'
  fi
  exit 0
fi
if [[ "${command}" == su\ -c\ * ]]; then
  remote="${command#su -c \'}"
  remote="${remote%\'}"
  if [[ "${remote}" == "dumpsys input" ]]; then
    [[ "${STUB_LAYOUT_ACTIVE:-0}" == "1" ]] && printf 'KeyLayoutFile: /product/usr/keylayout/Vendor_1a86_Product_fe00.kl\n'
    exit 0
  fi
  remote="${remote//\/data\/adb/${STUB_DEVICE_ROOT}/data/adb}"
  bash -c "${remote}"
  exit "$?"
fi
printf 'unexpected stub adb command: %s\n' "${command}" >&2
exit 97
STUB
chmod 755 "${work}/bin/adb"

cat > "${work}/generic.kl" <<'EOF'
# Generic key layout
key 158   BACK
key 187   F17
key 193   F23
EOF

mod="${work}/device/data/adb/modules/sugar-back-button"
kl="Vendor_1a86_Product_fe00.kl"

run_back() {
  rc=0
  env ADB="${work}/bin/adb" STUB_DEVICE_ROOT="${work}/device" STUB_COMMANDS="${commands}" \
    STUB_GENERIC="${work}/generic.kl" STUB_LAYOUT_ACTIVE="${active:-0}" STUB_ROOT="${root:-1}" \
    bash "${here}/fix-back-button.sh" "$@" > "${out}" 2>&1 || rc=$?
}

assert_contains() {
  local label="$1" want="$2"
  if grep -Fq -- "${want}" "${out}"; then
    ok "${label}"
  else
    bad "${label}: missing '${want}'"
    sed 's/^/      /' "${out}"
  fi
}

root=0 run_back
if [[ "${rc}" -ne 0 ]]; then ok "non-root shell is refused"; else bad "non-root shell was accepted"; fi
if [[ ! -d "${mod}" ]]; then ok "refusal installed nothing"; else bad "refusal still created a module"; fi

root=1 run_back --check
if [[ "${rc}" -eq 0 ]]; then ok "check on an absent module succeeds"; else bad "check exited ${rc}"; fi
assert_contains "absent module is named" "module   sugar-back-button absent"
assert_contains "inactive layout is reported" "is not loaded yet"

root=1 run_back
if [[ "${rc}" -eq 0 ]]; then ok "install succeeds with root staging"; else bad "install exited ${rc}"; fi
if [[ -f "${mod}/system/product/usr/keylayout/${kl}" && -f "${mod}/module.prop" ]]; then
  ok "module.prop and product keylayout are installed"
else
  bad "installed module files are missing"
fi
if grep -qx 'key 187   BACK' "${mod}/system/product/usr/keylayout/${kl}"; then
  ok "key 187 maps to BACK"
else
  bad "key 187 is not mapped to BACK"
fi
if [[ "$(wc -l < "${work}/generic.kl")" == "$(wc -l < "${mod}/system/product/usr/keylayout/${kl}")" ]] && \
   grep -qx 'key 158   BACK' "${mod}/system/product/usr/keylayout/${kl}" && \
   grep -qx 'key 193   F23' "${mod}/system/product/usr/keylayout/${kl}"; then
  ok "every other line of Generic.kl is preserved"
else
  bad "the rewritten keylayout did not preserve Generic.kl"
fi
if grep -Fq '/data/local/tmp' "${commands}"; then
  bad "staging used /data/local/tmp"
else
  ok "staging stays under /data/adb"
fi

active=1 run_back --check
if [[ "${rc}" -eq 0 ]]; then ok "check on an installed module succeeds"; else bad "check exited ${rc}"; fi
assert_contains "installed module is reported" "module   sugar-back-button present"
assert_contains "mapping is verified" "maps key 187 to BACK"
assert_contains "loaded layout is reported" "is loaded by 1 input device(s)"

# A Generic.kl without the F17 line must be refused, not guessed at.
cat > "${work}/generic-no-f17.kl" <<'EOF'
key 158   BACK
key 193   F23
EOF
cp "${work}/generic-no-f17.kl" "${work}/generic.kl"
rm -rf "${mod}"
root=1 run_back
if [[ "${rc}" -ne 0 ]] && [[ ! -d "${mod}" ]]; then
  ok "a Generic.kl without F17 is refused and installs nothing"
else
  bad "a Generic.kl without F17 was not refused cleanly"
fi

root=1 run_back --remove
if [[ "${rc}" -eq 0 ]] && [[ ! -d "${mod}" ]]; then
  ok "remove deletes the module"
else
  bad "remove did not delete the module"
fi

printf '\n%s passed, %s failed\n' "${pass}" "${fail}"
[[ "${fail}" -eq 0 ]]
