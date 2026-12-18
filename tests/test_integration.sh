#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK_DIR=$(mktemp -d)
trap 'rm -rf "${WORK_DIR}"' EXIT

MOCK_BIN="${WORK_DIR}/bin"
STATE_DIR="${WORK_DIR}/state"
ETC_DIR="${WORK_DIR}/etc"
mkdir -p "${MOCK_BIN}" "${STATE_DIR}" "${ETC_DIR}"

# Build a testable copy of harden.sh pointing /etc paths to ETC_DIR
TEST_SCRIPT="${WORK_DIR}/harden-test.sh"
sed -e "s|/etc/|${ETC_DIR}/|g" -e "s|^require_root$|:|g" "${REPO_ROOT}/harden.sh" > "${TEST_SCRIPT}"
chmod +x "${TEST_SCRIPT}"

# Initialize mock state: firewalld originally disabled & inactive, default zone 'lax'
printf "false\n" > "${STATE_DIR}/fw_enabled"
printf "false\n" > "${STATE_DIR}/fw_active"
printf "lax\n" > "${STATE_DIR}/fw_default_zone"
printf "cockpit dhcpv6-client ssh\n" > "${STATE_DIR}/fw_svcs_public"
printf "mdns\n" > "${STATE_DIR}/fw_svcs_drop"
printf "0\n" > "${STATE_DIR}/fw_fail_reload"
printf "kernel.kptr_restrict=1\nkernel.dmesg_restrict=0\nkernel.perf_event_paranoid=2\nnet.core.bpf_jit_harden=0\nkernel.split_lock_mitigate=0\n" > "${STATE_DIR}/sysctl_vals"

cat <<'MOCK' > "${MOCK_BIN}/systemctl"
#!/usr/bin/env bash
set -euo pipefail
state="${MOCK_STATE_DIR}"
args=()
for a in "$@"; do [[ "$a" != "--quiet" ]] && args+=("$a"); done
cmd="${args[0]:-}"
unit="${args[1]:-}"
[[ "${unit}" == "firewalld.service" ]] || exit 0
case "${cmd}" in
    is-enabled) [[ "$(cat "${state}/fw_enabled")" == "true" ]] ;;
    is-active)  [[ "$(cat "${state}/fw_active")" == "true" ]] ;;
    enable)     printf "true\n" > "${state}/fw_enabled" ;;
    disable)    printf "false\n" > "${state}/fw_enabled" ;;
    start)      printf "true\n" > "${state}/fw_active" ;;
    stop)       printf "false\n" > "${state}/fw_active" ;;
    reload|reload-or-restart) exit 0 ;;
esac
MOCK

cat <<'MOCK' > "${MOCK_BIN}/firewall-cmd"
#!/usr/bin/env bash
set -euo pipefail
state="${MOCK_STATE_DIR}"
zone="public"
for arg in "$@"; do
    case "${arg}" in
        --zone=*) zone="${arg#--zone=}" ;;
        --get-default-zone) cat "${state}/fw_default_zone"; exit 0 ;;
        --set-default-zone=*) printf "%s\n" "${arg#--set-default-zone=}" > "${state}/fw_default_zone"; exit 0 ;;
        --list-services) cat "${state}/fw_svcs_${zone}" 2>/dev/null || true; exit 0 ;;
        --query-service=*)
            svc="${arg#--query-service=}"
            grep -qw "${svc}" "${state}/fw_svcs_${zone}" 2>/dev/null && exit 0 || exit 1
            ;;
        --remove-service=*)
            svc="${arg#--remove-service=}"
            cur=$(cat "${state}/fw_svcs_${zone}" 2>/dev/null || true)
            new=$(echo "${cur}" | tr ' ' '\n' | grep -vx "${svc}" | tr '\n' ' ' | xargs || true)
            printf "%s\n" "${new}" > "${state}/fw_svcs_${zone}"
            exit 0
            ;;
        --add-service=*)
            svc="${arg#--add-service=}"
            cur=$(cat "${state}/fw_svcs_${zone}" 2>/dev/null || true)
            printf "%s\n" "$(echo "${cur} ${svc}" | xargs)" > "${state}/fw_svcs_${zone}"
            exit 0
            ;;
        --reload)
            [[ "$(cat "${state}/fw_fail_reload")" == "1" ]] && exit 1
            exit 0
            ;;
        --get-active-zones|--list-ports) exit 0 ;;
    esac
done
MOCK

cat <<'MOCK' > "${MOCK_BIN}/sysctl"
#!/usr/bin/env bash
set -euo pipefail
state="${MOCK_STATE_DIR}"
if [[ "${1:-}" == "-n" ]]; then
    grep -E "^${2}=" "${state}/sysctl_vals" | cut -d= -f2- || echo "0"
elif [[ "${1:-}" == "-w" ]]; then
    k="${2%%=*}"
    v="${2#*=}"
    grep -vE "^${k}=" "${state}/sysctl_vals" > "${state}/sysctl_vals.tmp" || true
    printf "%s=%s\n" "${k}" "${v}" >> "${state}/sysctl_vals.tmp"
    mv "${state}/sysctl_vals.tmp" "${state}/sysctl_vals"
elif [[ "${1:-}" == "--system" ]]; then
    conf="${MOCK_ETC_DIR}/sysctl.d/99-bluefin-hardening.conf"
    if [[ -f "${conf}" ]]; then
        while IFS='=' read -r k v; do
            k=$(echo "${k}" | xargs)
            v=$(echo "${v}" | xargs)
            [[ -z "${k}" || "${k}" == \#* ]] && continue
            grep -vE "^${k}=" "${state}/sysctl_vals" > "${state}/sysctl_vals.tmp" || true
            printf "%s=%s\n" "${k}" "${v}" >> "${state}/sysctl_vals.tmp"
            mv "${state}/sysctl_vals.tmp" "${state}/sysctl_vals"
        done < "${conf}"
    fi
fi
MOCK

cat <<'MOCK' > "${MOCK_BIN}/dconf"
#!/usr/bin/env bash
exit 0
MOCK

chmod +x "${MOCK_BIN}"/*
export PATH="${MOCK_BIN}:${PATH}"
export MOCK_STATE_DIR="${STATE_DIR}"
export MOCK_ETC_DIR="${ETC_DIR}"

echo "[1/5] Testing balanced -> balanced -> strict -> balanced idempotency..."
"${TEST_SCRIPT}" --profile balanced
"${TEST_SCRIPT}" --profile balanced
[[ "$(cat "${STATE_DIR}/fw_default_zone")" == "public" ]]
[[ "$(cat "${STATE_DIR}/fw_svcs_public")" == "ssh" ]]

"${TEST_SCRIPT}" --profile strict --blacklist-mei --lock-usb-on-lock
[[ "$(cat "${STATE_DIR}/fw_default_zone")" == "drop" ]]
[[ "$(cat "${STATE_DIR}/fw_svcs_drop")" == "" ]]
[[ "$(grep '^kernel.perf_event_paranoid=' "${STATE_DIR}/sysctl_vals" | cut -d= -f2)" == "3" ]]

"${TEST_SCRIPT}" --profile balanced
[[ "$(cat "${STATE_DIR}/fw_default_zone")" == "public" ]]
[[ "$(grep '^kernel.perf_event_paranoid=' "${STATE_DIR}/sysctl_vals" | cut -d= -f2)" == "2" ]]

echo "[2/5] Testing read-only --reset --dry-run..."
cp "${ETC_DIR}/bluefin-hardening-fw.state" "${WORK_DIR}/fw.before"
"${TEST_SCRIPT}" --reset --dry-run
diff -u "${WORK_DIR}/fw.before" "${ETC_DIR}/bluefin-hardening-fw.state"
[[ "$(cat "${STATE_DIR}/fw_default_zone")" == "public" ]]

echo "[3/5] Testing retry-safe failure retention on firewalld reload failure..."
printf "1\n" > "${STATE_DIR}/fw_fail_reload"
if "${TEST_SCRIPT}" --reset; then
    echo "Expected --reset to fail when firewalld reload fails" >&2
    exit 1
fi
[[ -f "${ETC_DIR}/bluefin-hardening-fw.state" ]]
[[ "$(cat "${STATE_DIR}/fw_active")" == "true" ]]

echo "[4/5] Testing full clean rollback on retry..."
printf "0\n" > "${STATE_DIR}/fw_fail_reload"
"${TEST_SCRIPT}" --reset
[[ ! -f "${ETC_DIR}/bluefin-hardening-fw.state" ]]
[[ ! -f "${ETC_DIR}/sysctl.d/99-bluefin-hardening.conf" ]]
[[ "$(cat "${STATE_DIR}/fw_default_zone")" == "lax" ]]
[[ "$(tr " " "\n" < "${STATE_DIR}/fw_svcs_public" | sort | xargs)" == "cockpit dhcpv6-client ssh" ]]
[[ "$(cat "${STATE_DIR}/fw_svcs_drop")" == "mdns" ]]
[[ "$(cat "${STATE_DIR}/fw_enabled")" == "false" ]]
[[ "$(cat "${STATE_DIR}/fw_active")" == "false" ]]

echo "[5/5] Testing legacy v0.2.0 single-line backup compatibility..."
printf "lax\nZONE_SVCS_public=ssh\n" > "${ETC_DIR}/bluefin-hardening-fw.state"
"${TEST_SCRIPT}" --reset
[[ "$(cat "${STATE_DIR}/fw_default_zone")" == "lax" ]]
[[ ! -f "${ETC_DIR}/bluefin-hardening-fw.state" ]]

echo "ALL INTEGRATION TESTS PASSED"
