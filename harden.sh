#!/usr/bin/env bash
set -euo pipefail

# bluefin-hardening: Modular, reversible /etc-based hardening for immutable Linux desktops (bootc / OSTree)
# License: MIT

VERSION="0.8.3"
PROFILE="balanced"
DRY_RUN=false
ACTION="apply"
SKIP_MODULES=""
BLACKLIST_MEI=false
LOCK_USB=false

SYSCTL_FILE="/etc/sysctl.d/99-bluefin-hardening.conf"
NM_FILE="/etc/NetworkManager/conf.d/99-bluefin-privacy.conf"
RESOLVED_FILE="/etc/systemd/resolved.conf.d/99-bluefin-privacy.conf"
MODPROBE_FILE="/etc/modprobe.d/99-bluefin-hardening.conf"
SSHD_FILE="/etc/ssh/sshd_config.d/00-bluefin-hardening.conf"
LEGACY_SSHD_FILE="/etc/ssh/sshd_config.d/99-bluefin-hardening.conf"
COREDUMP_FILE="/etc/systemd/coredump.conf.d/99-bluefin-hardening.conf"
DCONF_PROFILE="/etc/dconf/profile/user"
DCONF_DB_FILE="/etc/dconf/db/local.d/99-bluefin-privacy"
FW_BACKUP_FILE="/etc/bluefin-hardening-fw.state"
SYSCTL_BACKUP_FILE="/etc/bluefin-hardening-sysctl.state"

usage() {
    cat <<EOM
bluefin-hardening v${VERSION} — Reversible /etc hardening for immutable Linux desktops (tested on Bluefin Dakota)

Usage:
  sudo ./harden.sh [OPTIONS]

Options:
  --profile <balanced|strict>   Set hardening profile (default: balanced)
  --dry-run                     Preview changes without writing files
  --skip <list>                 Comma-separated modules to skip
                                (sysctl,network,modprobe,ssh,coredump,gnome,firewall)
  --blacklist-mei               Also blacklist Intel MEI modules (mei_me, mei_wdt)
  --lock-usb-on-lock            Block new USB devices while screen is locked (GNOME)
  --status                      Show active hardening status, firewall & Flatpak audit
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

    local target_dir tmp_file
    target_dir="$(dirname "${target}")"
    mkdir -p "${target_dir}"
    tmp_file=$(mktemp "${target_dir}/.bh-XXXXXX")
    if ! printf "%s\n" "${content}" > "${tmp_file}" || ! chmod 0644 "${tmp_file}" || ! mv -f "${tmp_file}" "${target}"; then
        rm -f "${tmp_file}"
        log_warn "Failed to atomically write ${target}"
        return 1
    fi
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
        else
            log_info "Yama LSM not active in running kernel; skipping yama.ptrace_scope."
        fi
        strict_block=$(cat <<EOM

# --- Strict Profile Additions (CIS Level 1-style) ---
${yama_line}
kernel.unprivileged_bpf_disabled = 1
net.core.bpf_jit_harden = 2
kernel.perf_event_paranoid = 3
# Re-enable split-lock mitigation (protects against bus-lock DoS on gaming kernels)
kernel.split_lock_mitigate = 1
# Restrict userfaultfd to CAP_SYS_PTRACE (mitigates kernel heap-spray exploits; kept default in balanced for Wine/Proton)
vm.unprivileged_userfaultfd = 0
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
# Managed by bluefin-hardening v${VERSION} (profile: ${PROFILE})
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

# Prevent unprivileged automatic loading of legacy TTY line disciplines
dev.tty.ldisc_autoload = 0
# Disable Multipath TCP (unused on desktop/gaming, reduces network attack surface)
net.mptcp.enabled = 0
${strict_block}
EOM
)

    if [[ "${DRY_RUN}" == false ]]; then
        if [[ -f "${SYSCTL_BACKUP_FILE}" ]]; then
            local tmp_snap
            tmp_snap=$(mktemp)
            while IFS='=' read -r bk bv; do
                [[ -z "${bk}" ]] && continue
                if awk -F= -v k="${bk}" '{ key=$1; gsub(/^[[:space:]]+|[[:space:]]+$/, "", key); if (key == k) { found=1; exit } } END { exit !found }' <<< "${content}"; then
                    printf "%s=%s\n" "${bk}" "${bv}" >> "${tmp_snap}"
                else
                    if ! sysctl -w "${bk}=${bv}" >/dev/null 2>&1; then
                        if [[ "${bk}" != "kernel.kexec_load_disabled" && "${bk}" != "kernel.unprivileged_bpf_disabled" ]]; then
                            log_warn "Failed to restore strict sysctl '${bk}=${bv}'; retaining in backup"
                            printf "%s=%s\n" "${bk}" "${bv}" >> "${tmp_snap}"
                        fi
                    fi
                fi
            done < "${SYSCTL_BACKUP_FILE}"
            mv "${tmp_snap}" "${SYSCTL_BACKUP_FILE}"
            chmod 0644 "${SYSCTL_BACKUP_FILE}"
        else
            : > "${SYSCTL_BACKUP_FILE}"
            chmod 0644 "${SYSCTL_BACKUP_FILE}"
        fi
        local cur
        while IFS='=' read -r k _; do
            k=$(echo "${k}" | xargs)
            [[ -z "${k}" || "${k}" == \#* ]] && continue
            if ! awk -F= -v k="${k}" '$1 == k { found=1; exit } END { exit !found }' "${SYSCTL_BACKUP_FILE}" 2>/dev/null; then
                cur=$(sysctl -n "${k}" 2>/dev/null || true)
                [[ -n "${cur}" ]] && printf "%s=%s\n" "${k}" "${cur}" >> "${SYSCTL_BACKUP_FILE}"
            fi
        done <<< "${content}"
    fi
    write_dropin "${SYSCTL_FILE}" "${content}"

    if [[ "${DRY_RUN}" == false ]]; then
        if ! sysctl --system >/dev/null 2>&1; then
            log_warn "Failed to reload sysctl parameters"
            return 1
        fi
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

    if [[ "${DRY_RUN}" == false && -f "${LEGACY_SSHD_FILE}" ]]; then
        rm -f "${LEGACY_SSHD_FILE}"
    fi
    write_dropin "${SSHD_FILE}" "${content}"

    if [[ "${DRY_RUN}" == false ]] && systemctl is-active --quiet sshd.service; then
        systemctl reload sshd.service
        log_ok "Reloaded sshd.service"
    fi
}

apply_coredump() {
    if is_skipped "coredump"; then
        log_info "Skipping coredump module."
        return 0
    fi

    local content
    content=$(cat <<'EOM'
# Managed by bluefin-hardening
# Prevent sensitive process memory from being written to disk on crash
[Coredump]
Storage=none
ProcessSizeMax=0
EOM
)

    write_dropin "${COREDUMP_FILE}" "${content}"
}

apply_gnome() {
    if is_skipped "gnome"; then
        log_info "Skipping gnome privacy module."
        return 0
    fi

    if ! command -v dconf >/dev/null 2>&1; then
        log_info "dconf not found; skipping GNOME privacy module."
        return 0
    fi

    if [[ ! -f "${DCONF_PROFILE}" ]]; then
        local profile_content
        profile_content=$(cat <<'EOM'
# Managed by bluefin-hardening
user-db:user
system-db:local
EOM
)
        write_dropin "${DCONF_PROFILE}" "${profile_content}"
    elif ! grep -qE "^[[:space:]]*system-db:local([[:space:]]|$)" "${DCONF_PROFILE}" 2>/dev/null; then
        if [[ "${DRY_RUN}" == true ]]; then
            log_dry "Would append system-db:local to existing ${DCONF_PROFILE}"
        else
            printf "\n# Added by bluefin-hardening\nsystem-db:local\n" >> "${DCONF_PROFILE}"
            log_ok "Appended system-db:local to ${DCONF_PROFILE}"
        fi
    fi

    local usb_block=""
    if [[ "${LOCK_USB}" == true ]]; then
        usb_block="
usb-protection=true
usb-protection-level='lockscreen'"
    fi

    local db_content
    db_content=$(cat <<EOM
# Managed by bluefin-hardening
# Disable automatic problem reporting, connectivity checks, and location services
[org/gnome/desktop/privacy]
report-technical-problems=false
send-software-usage-stats=false
remove-old-temp-files=true
remove-old-trash-files=true
old-files-age=uint32 14${usb_block}

[org/gnome/system/location]
enabled=false
EOM
)

    write_dropin "${DCONF_DB_FILE}" "${db_content}"

    if [[ "${DRY_RUN}" == false ]]; then
        dconf update 2>/dev/null || true
        log_ok "Updated dconf database"
    fi
}

_rollback_fw_start() {
    local was_active="$1"
    local was_enabled="$2"
    local rb_ok=true
    if [[ "${was_active}" == "false" ]]; then
        systemctl stop firewalld.service >/dev/null 2>&1 || rb_ok=false
    fi
    if [[ "${was_enabled}" == "false" ]]; then
        systemctl disable firewalld.service >/dev/null 2>&1 || rb_ok=false
    fi
    [[ "${rb_ok}" == true ]]
}

apply_firewall() {
    if is_skipped "firewall"; then
        log_info "Skipping firewall module."
        return 0
    fi

    if ! command -v firewall-cmd >/dev/null 2>&1; then
        log_info "firewall-cmd not found; skipping firewall module."
        return 0
    fi

    local target_zone="public"
    if [[ "${PROFILE}" == "strict" ]]; then
        target_zone="drop"
    fi

    if [[ "${DRY_RUN}" == true ]]; then
        log_dry "Would enable firewalld, set default zone to '${target_zone}' (leaving libvirt zone intact), and close unnecessary default services."
        return 0
    fi

    local was_enabled="true" was_active="true"
    systemctl is-enabled --quiet firewalld.service 2>/dev/null || was_enabled="false"
    systemctl is-active --quiet firewalld.service 2>/dev/null || was_active="false"

    if ! systemctl enable firewalld.service >/dev/null 2>&1; then
        log_warn "Failed to enable firewalld.service"
        return 1
    fi
    if ! systemctl start firewalld.service >/dev/null 2>&1; then
        log_warn "Failed to start firewalld.service"
        if [[ "${was_enabled}" == "false" ]]; then
            if ! systemctl disable firewalld.service >/dev/null 2>&1; then
                log_warn "Failed to revert firewalld.service enablement after start failure"
            fi
        fi
        return 1
    fi



    local created_backup=false
    if [[ ! -f "${FW_BACKUP_FILE}" ]]; then
        local orig_zone
        if ! orig_zone=$(firewall-cmd --get-default-zone 2>/dev/null) || [[ -z "${orig_zone}" ]]; then
            log_warn "Failed to query initial firewalld default zone"
            _rollback_fw_start "${was_active}" "${was_enabled}" || log_warn "Failed to revert firewalld service state after query error"
            return 1
        fi
        {
            printf "ZONE=%s\n" "${orig_zone}"
            printf "WAS_ENABLED=%s\n" "${was_enabled}"
            printf "WAS_ACTIVE=%s\n" "${was_active}"
        } > "${FW_BACKUP_FILE}"
        chmod 0644 "${FW_BACKUP_FILE}"
        created_backup=true
    elif grep -q "^TARGET_ZONE=" "${FW_BACKUP_FILE}" 2>/dev/null; then
        local leg_zone leg_svcs tmp_fw
        leg_zone=$(grep -m1 "^TARGET_ZONE=" "${FW_BACKUP_FILE}" | cut -d= -f2-)
        leg_svcs=$(grep -m1 "^SERVICES=" "${FW_BACKUP_FILE}" | cut -d= -f2-)
        if tmp_fw=$(mktemp "$(dirname "${FW_BACKUP_FILE}")/.bh-fw-XXXXXX") && { grep -vE "^(TARGET_ZONE|SERVICES)=" "${FW_BACKUP_FILE}" > "${tmp_fw}" || true; } &&
           printf "ZONE_SVCS_%s=%s\n" "${leg_zone}" "${leg_svcs}" >> "${tmp_fw}" &&
           chmod 0644 "${tmp_fw}" && mv -f "${tmp_fw}" "${FW_BACKUP_FILE}"; then
            :
        else
            rm -f "${tmp_fw:-}"
            log_warn "Failed to atomically migrate legacy firewall backup"
            return 1
        fi
    fi
    if ! grep -q "^ZONE_SVCS_${target_zone}=" "${FW_BACKUP_FILE}" 2>/dev/null; then
        local orig_svcs
        if ! orig_svcs=$(firewall-cmd --permanent --zone="${target_zone}" --list-services 2>/dev/null); then
            log_warn "Failed to query initial firewalld services for zone '${target_zone}'"
            if _rollback_fw_start "${was_active}" "${was_enabled}"; then
                [[ "${created_backup}" == true ]] && rm -f "${FW_BACKUP_FILE}"
            else
                log_warn "Failed to revert firewalld service state; kept ${FW_BACKUP_FILE}"
            fi
            return 1
        fi
        printf "ZONE_SVCS_%s=%s\n" "${target_zone}" "${orig_svcs}" >> "${FW_BACKUP_FILE}"
    fi

    if ! firewall-cmd --set-default-zone="${target_zone}" >/dev/null 2>&1; then
        log_warn "Failed to set firewalld default zone to ${target_zone}"
        return 1
    fi
    local svcs_to_remove=(cockpit dhcpv6-client)
    if [[ "${PROFILE}" == "strict" ]]; then
        svcs_to_remove+=(mdns ssh)
    fi
    for svc in "${svcs_to_remove[@]}"; do
        local q_rc=0
        firewall-cmd --permanent --zone="${target_zone}" --query-service="${svc}" >/dev/null 2>&1 || q_rc=$?
        if [[ "${q_rc}" -eq 0 ]]; then
            if ! firewall-cmd --permanent --zone="${target_zone}" --remove-service="${svc}" >/dev/null 2>&1; then
                log_warn "Failed to remove firewalld service '${svc}' from zone '${target_zone}'"
                return 1
            fi
        elif [[ "${q_rc}" -ne 1 ]]; then
            log_warn "Error querying firewalld service '${svc}' in zone '${target_zone}' (exit ${q_rc})"
            return 1
        fi
    done
    if ! firewall-cmd --reload >/dev/null 2>&1; then
        log_warn "Failed to reload firewalld configuration"
        return 1
    fi
    log_ok "Configured firewalld (default zone: ${target_zone}; libvirt zone preserved)"
}

reset_all() {
    local reset_ok=true
    log_info "Removing bluefin-hardening drop-in files..."
    local files=("${SYSCTL_FILE}" "${NM_FILE}" "${RESOLVED_FILE}" "${MODPROBE_FILE}" "${SSHD_FILE}" "${LEGACY_SSHD_FILE}" "${COREDUMP_FILE}" "${DCONF_DB_FILE}")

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

    if [[ -f "${DCONF_PROFILE}" ]]; then
        if grep -q "^# Managed by bluefin-hardening" "${DCONF_PROFILE}" 2>/dev/null; then
            if [[ "${DRY_RUN}" == true ]]; then
                log_dry "Would remove managed ${DCONF_PROFILE}"
            else
                rm -f "${DCONF_PROFILE}"
                log_ok "Removed ${DCONF_PROFILE}"
            fi
        elif grep -q "^# Added by bluefin-hardening" "${DCONF_PROFILE}" 2>/dev/null; then
            if [[ "${DRY_RUN}" == true ]]; then
                log_dry "Would remove added system-db:local line from ${DCONF_PROFILE}"
            else
                sed -i '/^# Added by bluefin-hardening$/,+1d' "${DCONF_PROFILE}"
                log_ok "Removed added system-db:local from ${DCONF_PROFILE}"
            fi
        fi
    fi

    if [[ -f "${FW_BACKUP_FILE}" ]]; then
        if [[ "${DRY_RUN}" == false ]] && grep -q "^TARGET_ZONE=" "${FW_BACKUP_FILE}" 2>/dev/null; then
            local leg_zone leg_svcs tmp_fw
            leg_zone=$(grep -m1 "^TARGET_ZONE=" "${FW_BACKUP_FILE}" | cut -d= -f2-)
            leg_svcs=$(grep -m1 "^SERVICES=" "${FW_BACKUP_FILE}" | cut -d= -f2-)
            if tmp_fw=$(mktemp "$(dirname "${FW_BACKUP_FILE}")/.bh-fw-XXXXXX") && { grep -vE "^(TARGET_ZONE|SERVICES)=" "${FW_BACKUP_FILE}" > "${tmp_fw}" || true; } &&
               printf "ZONE_SVCS_%s=%s\n" "${leg_zone}" "${leg_svcs}" >> "${tmp_fw}" &&
               chmod 0644 "${tmp_fw}" && mv -f "${tmp_fw}" "${FW_BACKUP_FILE}"; then
                :
            else
                rm -f "${tmp_fw:-}"
                log_warn "Failed to atomically migrate legacy firewall backup during reset"
                reset_ok=false
            fi
        fi
        local orig_zone="lax"
        if grep -q "^ZONE=" "${FW_BACKUP_FILE}"; then
            orig_zone=$(grep -m1 "^ZONE=" "${FW_BACKUP_FILE}" | cut -d= -f2-)
        else
            orig_zone=$(head -n1 "${FW_BACKUP_FILE}")
        fi
        if [[ "${DRY_RUN}" == true ]]; then
            log_dry "Would restore firewalld default zone to ${orig_zone} and remove ${FW_BACKUP_FILE}"
        else
            local fw_ok=true
            if command -v firewall-cmd >/dev/null 2>&1; then
                while IFS='=' read -r key val; do
                    if [[ "${key}" == ZONE_SVCS_* ]]; then
                        local z="${key#ZONE_SVCS_}"
                        for svc in ${val}; do
                            local q_rc=0
                            firewall-cmd --permanent --zone="${z}" --query-service="${svc}" >/dev/null 2>&1 || q_rc=$?
                            if [[ "${q_rc}" -eq 1 ]]; then
                                if ! firewall-cmd --permanent --zone="${z}" --add-service="${svc}" >/dev/null 2>&1; then
                                    log_warn "Failed to restore firewalld service '${svc}' in zone '${z}'"
                                    fw_ok=false
                                fi
                            elif [[ "${q_rc}" -ne 0 ]]; then
                                log_warn "Error querying firewalld service '${svc}' in zone '${z}' (exit ${q_rc})"
                                fw_ok=false
                            fi
                        done
                    fi
                done < "${FW_BACKUP_FILE}"
                if ! firewall-cmd --set-default-zone="${orig_zone}" >/dev/null 2>&1; then
                    log_warn "Failed to restore firewalld default zone to '${orig_zone}'"
                    fw_ok=false
                fi
                if ! firewall-cmd --reload >/dev/null 2>&1; then
                    log_warn "Failed to reload firewalld during reset"
                    fw_ok=false
                fi
            else
                log_warn "firewall-cmd not found; cannot restore firewalld state"
                fw_ok=false
            fi
            if ! grep -q "^WAS_ENABLED=" "${FW_BACKUP_FILE}" 2>/dev/null; then
                log_info "Legacy firewall backup did not record prior service enablement; keeping firewalld active."
            fi
            local was_enabled="true" was_active="true"
            grep -q "^WAS_ENABLED=false$" "${FW_BACKUP_FILE}" 2>/dev/null && was_enabled="false"
            grep -q "^WAS_ACTIVE=false$" "${FW_BACKUP_FILE}" 2>/dev/null && was_active="false"
            if [[ "${was_enabled}" == "true" ]]; then
                if ! systemctl enable firewalld.service >/dev/null 2>&1; then
                    log_warn "Failed to enable firewalld.service during reset"
                    fw_ok=false
                fi
            fi
            if [[ "${was_active}" == "true" ]]; then
                if ! systemctl start firewalld.service >/dev/null 2>&1; then
                    log_warn "Failed to start firewalld.service during reset"
                    fw_ok=false
                fi
            fi
            if [[ "${fw_ok}" == true ]]; then
                if [[ "${was_active}" == "false" ]]; then
                    if ! systemctl stop firewalld.service >/dev/null 2>&1; then
                        log_warn "Failed to stop firewalld.service during reset"
                        fw_ok=false
                    fi
                fi
                if [[ "${was_enabled}" == "false" ]]; then
                    if ! systemctl disable firewalld.service >/dev/null 2>&1; then
                        log_warn "Failed to disable firewalld.service during reset"
                        fw_ok=false
                    fi
                fi
            fi
            if [[ "${fw_ok}" == true ]]; then
                rm -f "${FW_BACKUP_FILE}"
                log_ok "Restored firewalld state (default zone: ${orig_zone})"
            else
                log_warn "Firewall restoration encountered errors; kept ${FW_BACKUP_FILE} for retry"
                reset_ok=false
            fi
        fi
    fi

    if [[ "${DRY_RUN}" == false ]]; then
        if [[ -f "${SYSCTL_BACKUP_FILE}" ]]; then
            local tmp_sys_snap sysctl_restore_ok=true
            tmp_sys_snap=$(mktemp)
            while IFS='=' read -r k v; do
                [[ -z "${k}" ]] && continue
                if ! sysctl -w "${k}=${v}" >/dev/null 2>&1; then
                    if [[ "${k}" != "kernel.kexec_load_disabled" && "${k}" != "kernel.unprivileged_bpf_disabled" ]]; then
                        log_warn "Failed to restore sysctl '${k}=${v}'"
                        printf "%s=%s\n" "${k}" "${v}" >> "${tmp_sys_snap}"
                        sysctl_restore_ok=false
                    fi
                fi
            done < "${SYSCTL_BACKUP_FILE}"
            if [[ "${sysctl_restore_ok}" == true ]]; then
                rm -f "${SYSCTL_BACKUP_FILE}" "${tmp_sys_snap}"
            else
                mv "${tmp_sys_snap}" "${SYSCTL_BACKUP_FILE}"
                chmod 0644 "${SYSCTL_BACKUP_FILE}"
                log_warn "Some sysctl keys failed to restore; kept ${SYSCTL_BACKUP_FILE} for retry"
                reset_ok=false
            fi
        fi
        if ! sysctl --system >/dev/null 2>&1; then
            log_warn "Failed to reload sysctl settings during reset"
            reset_ok=false
        fi
        systemctl reload-or-restart NetworkManager.service 2>/dev/null || true
        systemctl reload-or-restart systemd-resolved.service 2>/dev/null || true
        systemctl is-active --quiet sshd.service && systemctl reload sshd.service || true
        if command -v dconf >/dev/null 2>&1; then
            if ! dconf update 2>/dev/null; then
                log_warn "Failed to run dconf update during reset"
                reset_ok=false
            fi
        fi
        if [[ "${reset_ok}" != true ]]; then
            log_warn "Reset completed with errors."
            return 1
        fi
        log_ok "System defaults restored."
        if [[ "$(sysctl -n kernel.kexec_load_disabled 2>/dev/null || echo 0)" == "1" ]] || [[ "$(sysctl -n kernel.unprivileged_bpf_disabled 2>/dev/null || echo 0)" == "1" ]]; then
            log_warn "Note: One-way kernel sysctls (kexec_load_disabled / unprivileged_bpf_disabled) remain locked until reboot."
        fi
    fi
}

show_status() {
    echo "=== bluefin-hardening v${VERSION} status ==="
    for f in "${SYSCTL_FILE}" "${NM_FILE}" "${RESOLVED_FILE}" "${MODPROBE_FILE}" "${SSHD_FILE}" "${COREDUMP_FILE}" "${DCONF_DB_FILE}"; do
        if [[ -f "${f}" ]]; then
            printf "  [ACTIVE]   %s\n" "${f}"
        else
            printf "  [INACTIVE] %s\n" "${f}"
        fi
    done
    if [[ -f "${MODPROBE_FILE}" ]] && grep -q "blacklist mei" "${MODPROBE_FILE}" 2>/dev/null; then
        echo "  [ACTIVE]   Optional: Intel MEI blacklist (--blacklist-mei)"
    fi
    if [[ -f "${DCONF_DB_FILE}" ]] && grep -q "usb-protection=true" "${DCONF_DB_FILE}" 2>/dev/null; then
        echo "  [ACTIVE]   Optional: USB lock on lockscreen (--lock-usb-on-lock)"
    fi

    echo ""
    echo "=== Kernel, Boot & MAC Posture ==="
    if command -v mokutil >/dev/null 2>&1; then
        printf "  Secure Boot:              %s\n" "$(mokutil --sb-state 2>/dev/null | head -n1 || echo 'N/A')"
    fi
    if [[ -r /sys/kernel/security/lockdown ]]; then
        printf "  Kernel Lockdown:          %s\n" "$(cat /sys/kernel/security/lockdown)"
    fi
    printf "  kptr_restrict:            %s\n" "$(sysctl -n kernel.kptr_restrict 2>/dev/null || echo 'N/A')"
    printf "  dmesg_restrict:           %s\n" "$(sysctl -n kernel.dmesg_restrict 2>/dev/null || echo 'N/A')"
    if [[ -f /proc/sys/kernel/yama/ptrace_scope ]]; then
        printf "  yama.ptrace_scope:        %s\n" "$(sysctl -n kernel.yama.ptrace_scope)"
    else
        echo "  yama.ptrace_scope:        not available in kernel"
    fi
    printf "  split_lock_mitigate:      %s\n" "$(sysctl -n kernel.split_lock_mitigate 2>/dev/null || echo 'N/A')"
    printf "  unprivileged_bpf_disabled:%s\n" "$(sysctl -n kernel.unprivileged_bpf_disabled 2>/dev/null || echo 'N/A')"
    printf "  rp_filter (all):          %s\n" "$(sysctl -n net.ipv4.conf.all.rp_filter 2>/dev/null || echo 'N/A')"

    if mountpoint -q /sys/fs/selinux 2>/dev/null; then
        if [[ -r /sys/fs/selinux/enforce ]] && [[ "$(cat /sys/fs/selinux/enforce)" == "1" ]]; then
            echo "  SELinux:                  Enforcing"
        else
            echo "  SELinux:                  Permissive"
        fi
    else
        echo "  SELinux:                  not active"
    fi

    if [[ -r /sys/kernel/security/apparmor/profiles ]]; then
        local prof_count
        prof_count=$(wc -l < /sys/kernel/security/apparmor/profiles)
        printf "  AppArmor:                 active (%s profiles loaded)\n" "${prof_count}"
    elif command -v aa-status >/dev/null 2>&1; then
        echo "  AppArmor:                 loaded (not mounted/enforced)"
    fi

    echo ""
    echo "=== Local Privilege & Polkit Audit ==="
    local target_user="${SUDO_USER:-${USER:-root}}"
    printf "  User Groups (%s):      %s\n" "${target_user}" "$(id -nG "${target_user}" 2>/dev/null || echo 'N/A')"
    if [[ -d /etc/polkit-1/rules.d ]]; then
        local rules
        rules=$(ls -1 /etc/polkit-1/rules.d/*.rules 2>/dev/null || true)
        if [[ -n "${rules}" ]]; then
            while IFS= read -r r; do
                printf "  [POLKIT RULE] %s\n" "${r}"
            done <<< "${rules}"
        else
            echo "  Custom Polkit Rules:      none"
        fi
    fi

    echo ""
    echo "=== Firewall Posture ==="
    if command -v firewall-cmd >/dev/null 2>&1 && systemctl is-active --quiet firewalld.service; then
        if [[ "${EUID}" -ne 0 ]]; then
            local zone="unknown" svcs="none" ports="none" zone_xml=""
            if command -v gdbus >/dev/null 2>&1; then
                zone=$(gdbus call --system -d org.fedoraproject.FirewallD1 -o /org/fedoraproject/FirewallD1 -m org.fedoraproject.FirewallD1.getDefaultZone 2>/dev/null | sed -E "s/^\('([^']+)',\)$/\1/" || true)
            elif command -v busctl >/dev/null 2>&1; then
                zone=$(busctl --system call org.fedoraproject.FirewallD1 /org/fedoraproject/FirewallD1 org.fedoraproject.FirewallD1 getDefaultZone 2>/dev/null | awk -F'"' '{print $2}' || true)
            fi
            if [[ -z "${zone}" || "${zone}" == "unknown" ]] && [[ -r /etc/firewalld/firewalld.conf ]]; then
                zone=$(grep -E "^DefaultZone=" /etc/firewalld/firewalld.conf 2>/dev/null | cut -d= -f2- | tr -d '[:space:]' || echo "unknown")
            fi
            zone="${zone:-unknown}"
            if [[ -r "/etc/firewalld/zones/${zone}.xml" ]]; then
                zone_xml="/etc/firewalld/zones/${zone}.xml"
            elif [[ -r "/usr/lib/firewalld/zones/${zone}.xml" ]]; then
                zone_xml="/usr/lib/firewalld/zones/${zone}.xml"
            fi
            if [[ -n "${zone_xml}" ]]; then
                svcs=$(grep -oE '<service name="[^"]+"' "${zone_xml}" 2>/dev/null | cut -d'"' -f2 | tr '\n' ' ' | xargs || true)
                ports=$(grep -oE '<port port="[^"]+" protocol="[^"]+"' "${zone_xml}" 2>/dev/null | sed -E 's/<port port="([^"]+)" protocol="([^"]+)"/\1\/\2/' | tr '\n' ' ' | xargs || true)
            fi
            printf "  Default Zone:             %s\n" "${zone:-unknown}"
            printf "  Allowed Services:         %s\n" "${svcs:-none}"
            printf "  Open Ports:               %s\n" "${ports:-none}"
            if [[ -d /sys/class/net/virbr0 ]]; then
                echo "  Libvirt Zone:             active (virbr0 NAT preserved)"
            fi
        else
            local zone svcs ports
            zone=$(firewall-cmd --get-default-zone 2>/dev/null || echo "unknown")
            svcs=$(firewall-cmd --zone="${zone}" --list-services 2>/dev/null || echo "none")
            ports=$(firewall-cmd --zone="${zone}" --list-ports 2>/dev/null || echo "none")
            printf "  Default Zone:             %s\n" "${zone}"
            printf "  Allowed Services:         %s\n" "${svcs:-none}"
            printf "  Open Ports:               %s\n" "${ports:-none}"
            if firewall-cmd --get-active-zones 2>/dev/null | grep -q "^libvirt"; then
                echo "  Libvirt Zone:             active (virbr0 NAT preserved)"
            fi
        fi
    else
        echo "  firewalld:                inactive"
    fi

    if command -v flatpak >/dev/null 2>&1; then
        echo ""
        echo "=== Flatpak Broad Permission Audit (--filesystem=host / home) ==="
        local perms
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
            if [[ $# -lt 2 ]]; then
                echo "Error: --profile requires a value ('balanced' or 'strict')." >&2
                exit 1
            fi
            PROFILE="$2"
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
            if [[ $# -lt 2 || -z "$2" ]]; then
                echo "Error: --skip requires a comma-separated list of modules." >&2
                exit 1
            fi
            SKIP_MODULES="$2"
            IFS=',' read -ra _skip_arr <<< "${SKIP_MODULES}"
            for _m in "${_skip_arr[@]}"; do
                case "${_m}" in
                    sysctl|network|modprobe|ssh|coredump|gnome|firewall) ;;
                    *)
                        log_warn "Unknown module '${_m}' in --skip (valid: sysctl,network,modprobe,ssh,coredump,gnome,firewall)"
                        ;;
                esac
            done
            shift 2
            ;;
        --blacklist-mei)
            BLACKLIST_MEI=true
            shift
            ;;
        --lock-usb-on-lock)
            LOCK_USB=true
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

GLOBAL_OK=true
try_module() {
    "$@" || {
        log_warn "Module '$1' encountered errors."
        GLOBAL_OK=false
    }
}

case "${ACTION}" in
    status)
        show_status
        ;;
    reset)
        reset_all || exit 1
        ;;
    apply)
        log_info "Applying bluefin-hardening v${VERSION} (profile: ${PROFILE}, dry-run: ${DRY_RUN})..."
        try_module apply_sysctl
        try_module apply_network
        try_module apply_modprobe
        try_module apply_ssh
        try_module apply_coredump
        try_module apply_gnome
        try_module apply_firewall
        if [[ "${GLOBAL_OK}" != true ]]; then
            log_warn "Completed with module errors. Run './harden.sh --status' or '--reset' to review."
            exit 1
        fi
        log_ok "Done. Run './harden.sh --status' to verify active settings."
        ;;
esac
