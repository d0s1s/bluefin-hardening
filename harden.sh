#!/usr/bin/env bash
set -euo pipefail

# bluefin-hardening: Modular, reversible /etc-based hardening for Bluefin & Dakota
# License: MIT

VERSION="0.1.0"
PROFILE="balanced"
DRY_RUN=false
ACTION="apply"
SKIP_MODULES=""
BLACKLIST_MEI=false

SYSCTL_FILE="/etc/sysctl.d/99-bluefin-hardening.conf"
NM_FILE="/etc/NetworkManager/conf.d/99-bluefin-privacy.conf"
RESOLVED_FILE="/etc/systemd/resolved.conf.d/99-bluefin-privacy.conf"
MODPROBE_FILE="/etc/modprobe.d/99-bluefin-hardening.conf"
SSHD_FILE="/etc/ssh/sshd_config.d/99-bluefin-hardening.conf"

usage() {
    cat <<EOM
bluefin-hardening v${VERSION} — Reversible /etc hardening for Bluefin & Dakota

Usage:
  sudo ./harden.sh [OPTIONS]

Options:
  --profile <balanced|strict>   Set hardening profile (default: balanced)
  --dry-run                     Preview changes without writing files
  --skip <list>                 Comma-separated modules to skip (sysctl,network,modprobe,ssh)
  --blacklist-mei               Also blacklist Intel MEI modules (mei_me, mei_wdt)
  --status                      Show active hardening status and audit Flatpak permissions
  --reset                       Remove all drop-in files created by this tool and reload defaults
  -h, --help                    Show this help message
EOM
}

log_info()  { printf "\033[1;34m[INFO]\033[0m %s\n" "$1"; }
log_ok()    { printf "\033[1;32m[OK]\033[0m   %s\n" "$1"; }
log_warn()  { printf "\033[1;33m[WARN]\033[0m %s\n" "$1"; }
log_dry()   { printf "\033[1;35m[DRY]\033[0m  %s\n" "$1"; }

is_skipped() {
    [[ ",${SKIP_MODULES}," == *",$1,"* ]]
}

require_root() {
    if [[ "${EUID}" -ne 0 && "${DRY_RUN}" == false && "${ACTION}" != "status" ]]; then
        echo "Error: Please run as root (e.g., sudo ./harden.sh) or use --dry-run." >&2
        exit 1
    fi
}

write_dropin() {
    local target="$1"
    local content="$2"

    if [[ "${DRY_RUN}" == true ]]; then
        log_dry "Would write ${target}:"
        printf "%s\n---\n" "${content}"
        return 0
    fi

    mkdir -p "$(dirname "${target}")"
    printf "%s\n" "${content}" > "${target}"
    chmod 0644 "${target}"
    log_ok "Written ${target}"
}

apply_sysctl() {
    if is_skipped "sysctl"; then
        log_info "Skipping sysctl module."
        return 0
    fi

    local strict_block=""
    if [[ "${PROFILE}" == "strict" ]]; then
        local yama_line=""
        if [[ -f /proc/sys/kernel/yama/ptrace_scope ]]; then
            yama_line="kernel.yama.ptrace_scope = 2"
        fi
        strict_block=$(cat <<EOM

# --- Strict Profile Additions (CIS Level 1-style) ---
${yama_line}
kernel.unprivileged_bpf_disabled = 1
net.core.bpf_jit_harden = 2
kernel.perf_event_paranoid = 3
EOM
)
    else
        strict_block=$(cat <<'EOM'

# --- Balanced Profile Notes ---
# kernel.yama.ptrace_scope kept at default to preserve Steam/Proton & debugger compatibility.
EOM
)
    fi

    local content
    content=$(cat <<EOM
# Managed by bluefin-hardening (profile: ${PROFILE})
# Safe to inspect or remove via: sudo ./harden.sh --reset

# --- Kernel Information Leak Protection ---
kernel.kptr_restrict = 2
kernel.dmesg_restrict = 1
kernel.kexec_load_disabled = 1

# --- Filesystem & Core Dump Hardening ---
fs.protected_fifos = 2
fs.protected_regular = 2
fs.protected_hardlinks = 1
fs.protected_symlinks = 1
fs.suid_dumpable = 0

# --- Network Stack Hardening ---
net.ipv4.tcp_syncookies = 1
net.ipv4.tcp_rfc1337 = 1
net.ipv4.conf.all.rp_filter = 1
net.ipv4.conf.default.rp_filter = 1

# Disable ICMP redirects & source routing
net.ipv4.conf.all.accept_redirects = 0
net.ipv4.conf.default.accept_redirects = 0
net.ipv4.conf.all.secure_redirects = 0
net.ipv4.conf.default.secure_redirects = 0
net.ipv4.conf.all.send_redirects = 0
net.ipv4.conf.default.send_redirects = 0
net.ipv4.conf.all.accept_source_route = 0
net.ipv4.conf.default.accept_source_route = 0

net.ipv6.conf.all.accept_redirects = 0
net.ipv6.conf.default.accept_redirects = 0
net.ipv6.conf.all.accept_source_route = 0
net.ipv6.conf.default.accept_source_route = 0

# Ignore broadcast/bogus ICMP messages
net.ipv4.icmp_echo_ignore_broadcasts = 1
net.ipv4.icmp_ignore_bogus_error_responses = 1
net.ipv4.tcp_timestamps = 0
${strict_block}
EOM
)

    write_dropin "${SYSCTL_FILE}" "${content}"

    if [[ "${DRY_RUN}" == false ]]; then
        sysctl --system >/dev/null
        log_ok "Reloaded sysctl parameters"
    fi
}

apply_network() {
    if is_skipped "network"; then
        log_info "Skipping network privacy module."
        return 0
    fi

    local nm_content
    nm_content=$(cat <<'EOM'
# Managed by bluefin-hardening
# Randomize MAC address during Wi-Fi scanning and per-connection
[device]
wifi.scan-rand-mac-address=yes

[connection]
wifi.cloned-mac-address=stable
ethernet.cloned-mac-address=preserve
EOM
)

    local resolved_content
    resolved_content=$(cat <<'EOM'
# Managed by bluefin-hardening
# Enable opportunistic DNS-over-TLS and DNSSEC validation without breaking captive portals
[Resolve]
DNSOverTLS=opportunistic
DNSSEC=allow-downgrade
EOM
)

    write_dropin "${NM_FILE}" "${nm_content}"
    write_dropin "${RESOLVED_FILE}" "${resolved_content}"

    if [[ "${DRY_RUN}" == false ]]; then
        systemctl reload-or-restart NetworkManager.service 2>/dev/null || true
        systemctl reload-or-restart systemd-resolved.service 2>/dev/null || true
        log_ok "Reloaded NetworkManager and systemd-resolved"
    fi
}

apply_modprobe() {
    if is_skipped "modprobe"; then
        log_info "Skipping modprobe module."
        return 0
    fi

    local mei_lines=""
    if [[ "${BLACKLIST_MEI}" == true ]]; then
        mei_lines=$(cat <<'EOM'

# Intel Management Engine Interface (opt-in via --blacklist-mei)
install mei_me /bin/false
blacklist mei_me
install mei_wdt /bin/false
blacklist mei_wdt
EOM
)
    fi

    local content
    content=$(cat <<EOM
# Managed by bluefin-hardening
# Disable uncommon/legacy filesystems to reduce kernel attack surface
install cramfs /bin/false
blacklist cramfs
install freevxfs /bin/false
blacklist freevxfs
install jffs2 /bin/false
blacklist jffs2
install hfs /bin/false
blacklist hfs
install hfsplus /bin/false
blacklist hfsplus
install udf /bin/false
blacklist udf

# Disable uncommon network protocols
install dccp /bin/false
blacklist dccp
install sctp /bin/false
blacklist sctp
install rds /bin/false
blacklist rds
install tipc /bin/false
blacklist tipc
${mei_lines}
EOM
)

    write_dropin "${MODPROBE_FILE}" "${content}"
}

apply_ssh() {
    if is_skipped "ssh"; then
        log_info "Skipping ssh module."
        return 0
    fi

    if [[ ! -d /etc/ssh ]]; then
        log_info "/etc/ssh not found; skipping sshd hardening."
        return 0
    fi

    local content
    content=$(cat <<'EOM'
# Managed by bluefin-hardening
# Enforce key-based authentication and disable root login
PermitRootLogin no
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitEmptyPasswords no
X11Forwarding no
MaxAuthTries 3
EOM
)

    write_dropin "${SSHD_FILE}" "${content}"

    if [[ "${DRY_RUN}" == false ]] && systemctl is-active --quiet sshd.service; then
        systemctl reload sshd.service
        log_ok "Reloaded sshd.service"
    fi
}

reset_all() {
    log_info "Removing bluefin-hardening drop-in files..."
    local files=("${SYSCTL_FILE}" "${NM_FILE}" "${RESOLVED_FILE}" "${MODPROBE_FILE}" "${SSHD_FILE}")

    for f in "${files[@]}"; do
        if [[ -f "${f}" ]]; then
            if [[ "${DRY_RUN}" == true ]]; then
                log_dry "Would remove ${f}"
            else
                rm -f "${f}"
                log_ok "Removed ${f}"
            fi
        fi
    done

    if [[ "${DRY_RUN}" == false ]]; then
        sysctl --system >/dev/null
        systemctl reload-or-restart NetworkManager.service 2>/dev/null || true
        systemctl reload-or-restart systemd-resolved.service 2>/dev/null || true
        systemctl is-active --quiet sshd.service && systemctl reload sshd.service || true
        log_ok "System defaults restored."
    fi
}

show_status() {
    echo "=== bluefin-hardening status ==="
    for f in "${SYSCTL_FILE}" "${NM_FILE}" "${RESOLVED_FILE}" "${MODPROBE_FILE}" "${SSHD_FILE}"; do
        if [[ -f "${f}" ]]; then
            printf "  [ACTIVE]   %s\n" "${f}"
        else
            printf "  [INACTIVE] %s\n" "${f}"
        fi
    done

    echo ""
    echo "=== Kernel & MAC Posture ==="
    printf "  kptr_restrict:            %s\n" "$(sysctl -n kernel.kptr_restrict 2>/dev/null || echo 'N/A')"
    printf "  dmesg_restrict:           %s\n" "$(sysctl -n kernel.dmesg_restrict 2>/dev/null || echo 'N/A')"
    printf "  yama.ptrace_scope:        %s\n" "$(sysctl -n kernel.yama.ptrace_scope 2>/dev/null || echo 'N/A')"
    printf "  unprivileged_bpf_disabled:%s\n" "$(sysctl -n kernel.unprivileged_bpf_disabled 2>/dev/null || echo 'N/A')"
    printf "  rp_filter (all):          %s\n" "$(sysctl -n net.ipv4.conf.all.rp_filter 2>/dev/null || echo 'N/A')"

    if command -v aa-status >/dev/null 2>&1; then
        if aa-status --enabled 2>/dev/null; then
            echo "  AppArmor:                 enabled"
        else
            echo "  AppArmor:                 loaded (not mounted/enforced)"
        fi
    fi

    if command -v flatpak >/dev/null 2>&1; then
        echo ""
        echo "=== Flatpak Broad Permission Audit (--filesystem=host / home) ==="
        while IFS= read -r app; do
            [[ -z "${app}" ]] && continue
            perms=$(flatpak info --show-permissions "${app}" 2>/dev/null || true)
            if grep -qE "filesystems=.*(host|home)" <<< "${perms}"; then
                printf "  [BROAD] %s\n" "${app}"
            fi
        done < <(flatpak list --app --columns=application 2>/dev/null)
    fi
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --profile)
            PROFILE="${2:-}"
            if [[ "${PROFILE}" != "balanced" && "${PROFILE}" != "strict" ]]; then
                echo "Error: --profile must be 'balanced' or 'strict'." >&2
                exit 1
            fi
            shift 2
            ;;
        --dry-run)
            DRY_RUN=true
            shift
            ;;
        --skip)
            SKIP_MODULES="${2:-}"
            shift 2
            ;;
        --blacklist-mei)
            BLACKLIST_MEI=true
            shift
            ;;
        --status)
            ACTION="status"
            shift
            ;;
        --reset)
            ACTION="reset"
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "Unknown option: $1" >&2
            usage
            exit 1
            ;;
    esac
done

require_root

case "${ACTION}" in
    status)
        show_status
        ;;
    reset)
        reset_all
        ;;
    apply)
        log_info "Applying bluefin-hardening (profile: ${PROFILE}, dry-run: ${DRY_RUN})..."
        apply_sysctl
        apply_network
        apply_modprobe
        apply_ssh
        log_ok "Done. Run 'sudo ./harden.sh --status' to verify active settings."
        ;;
esac
