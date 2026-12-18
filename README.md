<p align="center">
  <img src="gui/io.github.d0s1s.BluefinHardening.png" alt="Bluefin Hardening Logo" width="128" height="128">
</p>

# bluefin-hardening

Modular, opt-in, and 100% reversible post-installation hardening baseline for **Bluefin Dakota** (and other `bootc` / Fedora Atomic desktops).

Inspired by **secureblue**, **nix-mineral**, and **SpiritualMachines/os-hardening**, this project provides a transparent `/etc`-only security baseline without requiring custom image layers or breaking core desktop workflows (Flatpak, Podman/Distrobox, `libvirt` VMs, or gaming).

## Design Principles
- **`/etc`-Only & Immutable-Friendly:** Uses standard drop-in directories (`/etc/sysctl.d/`, `/etc/NetworkManager/conf.d/`, `/etc/systemd/resolved.conf.d/`, `/etc/modprobe.d/`, `/etc/ssh/sshd_config.d/`, `/etc/systemd/coredump.conf.d/`, `/etc/dconf/db/local.d/`). Survives `bootc` OS updates cleanly.
- **Auditable & Idempotent:** Every configuration file is human-readable and commented. Safe to re-run at any time.
- **Dry-Run First:** Preview every file and parameter change with `--dry-run` before touching your system.
- **One-Command Rollback:** Revert all changes (including your original `firewalld` zone such as `lax` / `FedoraWorkstation`) back to OS defaults anytime with `--reset`.

---

## Profiles

- **`balanced` (Default / Gaming, VMs & Dev Safe):**
  - **Network Stack (`sysctl`):** Reverse-path filtering (`rp_filter`), SYN cookies, ignore ICMP redirects & source routing, TCP timestamps off.
  - **Kernel & FS (`sysctl`):** `kptr_restrict=2`, `dmesg_restrict=1`, `kexec_load_disabled=1`, `protected_fifos=2`, `protected_regular=2`, `suid_dumpable=0`.
  - **Firewall (`firewalld`):** Switches from the permissive default zone (`lax`, which leaves ports `1025-65535` open) to `public`, closing `cockpit` and `dhcpv6-client` while preserving the `libvirt` NAT bridge (`virbr0`) intact.
  - **Compatibility:** Preserves `ptrace` for Steam/Proton/debuggers and unprivileged user namespaces for Flatpak and Podman.
- **`strict` (CIS Level 1-Style Workstation):** *(Automatically skips `yama.ptrace_scope` with an informational log on kernels without Yama LSM active, such as Dakota/OGC)*
  - Includes everything in `balanced`, plus `yama.ptrace_scope=2` (when Yama LSM is available in the kernel), `unprivileged_bpf_disabled=1`, `bpf_jit_harden=2`, `perf_event_paranoid=3`, `kernel.split_lock_mitigate=1` (restoring bus-lock DoS protection on gaming kernels), and sets the default `firewalld` zone to `drop` (also closing `mdns` and `ssh`, while keeping `libvirt` `virbr0` untouched).
- **Shared Layers (Both Profiles):**
  - **Coredump Protection (`systemd-coredump`):** Disables saving process crash dumps to disk (`Storage=none`, `ProcessSizeMax=0`) to prevent credential leaks.
  - **Desktop Privacy (`dconf`):** Disables automatic problem reporting, usage statistics, and location services, and enables automatic cleanup of old temp/trash files (14 days).
  - **Network Privacy:** Wi-Fi MAC randomization (`NetworkManager`) + opportunistic DNS-over-TLS & DNSSEC (`systemd-resolved`).
  - **Kernel Modules (`modprobe`):** Blacklists legacy/rare filesystems (`cramfs`, `freevxfs`, `jffs2`, `hfs`, `hfsplus`, `udf`) & network protocols (`dccp`, `sctp`, `rds`, `tipc`). Optional `--blacklist-mei` flag.
  - **SSH (`sshd_config.d`):** Disables root login and password authentication (key-only auth) if `sshd` is active.

---

## Quick Start

```bash
git clone https://github.com
cd bluefin-hardening
chmod +x harden.sh

# 1. Preview changes without modifying anything
sudo ./harden.sh --profile balanced --dry-run

# 2. Apply the balanced profile (recommended for gaming, VMs & containers)
sudo ./harden.sh --profile balanced

# 3. Or apply the strict profile (workstations without gaming/ptrace needs)
sudo ./harden.sh --profile strict
```

### Additional Options

```bash
# Check current hardening status, Secure Boot/Lockdown, firewall & Flatpak audit
./harden.sh --status

# Skip specific modules (comma-separated: sysctl,network,modprobe,ssh,coredump,gnome,firewall)
sudo ./harden.sh --profile balanced --skip firewall,gnome

# Also blacklist Intel MEI modules (only if you don't use Intel AMT/vPro)
sudo ./harden.sh --profile balanced --blacklist-mei

# Block new USB devices while screen is locked (GNOME)
sudo ./harden.sh --profile balanced --lock-usb-on-lock

# Revert all changes and restore OS defaults (including original firewall zone)
sudo ./harden.sh --reset
```

## Disclaimer
Review `harden.sh` before running it on your machine. While designed to preserve full desktop usability, always keep a recovery path in mind when modifying system security settings.

---

## Graphical Interface (GTK4 / Libadwaita Flatpak)

A native GTK4 / Libadwaita GUI is included for point-and-click configuration, live `--dry-run` previews, and one-click rollback via `pkexec`.

### Option 1: Install Pre-built Flatpak (Recommended — No build tools required)
Download `bluefin-hardening.flatpak` from the [Releases](../../releases/latest) section on the right sidebar and double-click it to install via Bazaar / GNOME Software, or run:
```bash
flatpak install --user -y ./bluefin-hardening.flatpak
```

### Option 2: Run Directly from Source (No Flatpak needed)
```bash
python3 gui/bluefin_hardening_gui.py
```

### Option 3: Build the Flatpak Bundle from Source (Developers only)
```bash
# Requires flatpak-builder and the GNOME 51 SDK
flatpak install --system -y flathub org.gnome.Sdk//51
flatpak-builder --user --force-clean --repo=repo build-dir gui/io.github.d0s1s.BluefinHardening.yml
flatpak build-bundle repo bluefin-hardening.flatpak io.github.d0s1s.BluefinHardening
flatpak install --user -y ./bluefin-hardening.flatpak
```
