# Changelog

All notable changes to `immutable-shield` are documented in this file.

## v0.9.0 - 2026-12-19
- **Rebranded to Immutable Shield (`io.github.d0s1s.ImmutableShield`):** Renamed the project, Flatpak App ID, desktop metadata, and repository to `Immutable Shield` so it reflects its distro-agnostic `/etc` design without using trademarked distro names.
- **Immutable Release Tarball Asset:** GitHub Releases now publish an explicit `immutable-shield-<version>.tar.gz` payload archive and `.sha256` checksum alongside the standalone `.flatpak` bundle.

## v0.8.7 - 2026-12-18
- **Resolve Header Shield Icon Across All Install Layouts:** Searches `/app/share/icons/hicolor/` and `/app/share/immutable-shield/` in addition to the local `gui/` directory so the in-app shield banner renders identically in both standalone `.flatpak` bundle releases and `extra-data` packages.

## v0.8.6 - 2026-12-18
- **In-App Heraldic Shield Header:** Added a compact centered header banner displaying the `56x56` Immutable Shield shield emblem and subtitle inside the main GTK4 window.

## v0.8.5 - 2026-12-18
- **Updated Heraldic Shield & Dino Emblem Icon:** Redesigned `io.github.d0s1s.ImmutableShield.svg` and `128x128` `.png` with a custom heraldic shield silhouette, minimalist geometric dinosaur emblem, and security lock badge.

## v0.8.4 - 2026-12-18
- **Crisp Monospace Console Output (`Gtk.Label`):** Replaced `Gtk.TextView` in the posture/command output pane with a selectable `monospace` `Gtk.Label` so uppercase glyphs render cleanly on GTK 4.22 / Wayland with zero line-texture clipping.

## v0.8.3 - 2026-12-18
- **Improved Monospace Output Line Spacing (`Gtk.TextView`):** Added `pixels_above_lines=2` and `pixels_below_lines=2` to the command output view so uppercase letters and `===` section headers never clip against adjacent line bounds.

## v0.8.2 - 2026-12-18
- **Support `/app/extra` (`extra-data`) Script Streaming in Flatpak:** Streams `harden.sh` over `stdin` with SHA-256 verification whenever running inside Flatpak from any `/app/` path (supporting both `/app/share/` bundle builds and `/app/extra/` `extra-data` packages such as FlatPark).

## v0.8.1 - 2026-12-18
- **Host Desktop Color-Scheme Sync in Flatpak (`do_startup`):** Reads `org.gnome.desktop.interface color-scheme` from the host (`flatpak-spawn --host gsettings`) when running inside the Flatpak sandbox so `prefer-dark` / `prefer-light` is honored reliably even when the XDG Settings portal is unavailable.
- **Plain `&` Row Titles (`set_use_markup(False)`):** Explicitly disables Pango markup parsing on `Adw.SwitchRow` titles to eliminate `Gtk-WARNING` markup logs on startup.

## v0.8.0 - 2026-12-18
- **Kernel Attack Surface Reduction (`sysctl`):** Added `dev.tty.ldisc_autoload = 0` (blocks unprivileged TTY line-discipline autoloading) and `net.mptcp.enabled = 0` (disables Multipath TCP) to the baseline profile (`balanced` and `strict`).
- **Strict-Mode `userfaultfd` Restriction:** Added `vm.unprivileged_userfaultfd = 0` to `--profile strict` (restricting `userfaultfd` to `CAP_SYS_PTRACE` against kernel heap-spray exploits while keeping `balanced` untouched for Wine/Proton compatibility).

## v0.7.6 - 2026-12-18
- **D-Bus Unprivileged `firewalld` Zone Query (`--status`):** Queries `org.fedoraproject.FirewallD1.getDefaultZone` over system D-Bus (`gdbus` / `busctl`) when running as an unprivileged user so `Default Zone`, `Allowed Services`, and `Open Ports` render accurately in the Flatpak GUI even when `/etc/firewalld/firewalld.conf` is `0640` root-only.

## v0.7.5 - 2026-12-18
- **Unprivileged `firewalld` Posture Inspection (`--status`):** Reads `DefaultZone` from `/etc/firewalld/firewalld.conf` and permanent `<service>` / `<port>` rules from `/etc/firewalld/zones/<zone>.xml` (falling back to `/usr/lib/firewalld/zones/`) when running as a regular user in the Flatpak GUI, displaying full zone, service, port, and `virbr0` status without requiring `pkexec` or `sudo` on startup.

## v0.7.4 - 2026-12-18
- **Deterministic Integration Test Suite (`tests/test_integration.sh`):** Added end-to-end mocked integration tests validating `balanced` <-> `strict` idempotency, `sysctl` downgrade restoration, read-only `--reset --dry-run`, retry-safe snapshot retention on `firewalld` errors, unit `enabled`/`active` rollback, and legacy `v0.2.0` backup compatibility.
- **GitHub Actions CI Integration Execution:** Wired `./tests/test_integration.sh` and `bash -n` checks into `.github/workflows/ci.yml` on every push and pull request.
- **Local Scope Hygiene (`show_status`):** Declared `local perms` in the Flatpak permission audit loop so zero un-scoped loop variables remain in `harden.sh`.

## v0.7.3 - 2026-12-17
- **Plain `&` Row Titles (`set_use_markup(False)`):** Replaced `&amp;` entities with plain `&` on `Adw.SwitchRow` titles and disabled Pango markup parsing (`row.set_use_markup(False)`) so titles render cleanly across all Libadwaita versions.
- **Top-Level `_rollback_fw_start` & Hardened Legacy Migration:** Moved `_rollback_fw_start()` to top-level scope, guarded `mktemp` failures under `set -u`, and handled empty `grep -vE` output cleanly during legacy firewall backup migration.
- **Explicit Optional Feature Telemetry (`--status`):** Displays `[ACTIVE] Optional: Intel MEI blacklist` and `[ACTIVE] Optional: USB lock on lockscreen` in `--status` when enabled on disk.
- **Documentation & Continuous Integration:** Added rollback note to `README.md` clarifying that manual file deletion does not revert `firewalld` state, and added `.github/workflows/ci.yml` (`bash -n`, `shellcheck`, `py_compile`, and root dry-run smoke tests).

## v0.7.2 - 2026-12-17
- **Native `Adw.StyleManager` Theme Handling (`do_startup`):** Removed the synchronous `gsettings` dark-theme override on startup so Libadwaita tracks the system desktop color scheme natively without blocking startup.
- **Disable Refresh Button While Busy (`set_busy`):** Stored `self.refresh_btn` on the window instance and disabled it alongside action buttons during active operations.
- **Explicit `subprocess.run` `kwargs` Handling:** Separated `stdin=subprocess.DEVNULL` and `input=stdin_data` via `run_kwargs` for clarity and maintainability.

## v0.7.1 - 2026-12-17
- **Atomic Legacy `firewalld` Backup Migration:** Migrates `TARGET_ZONE` / `SERVICES` snapshots via `mktemp` + `mv` during both apply and `--reset` instead of in-place `sed -i` + append.
- **Strict `sysctl --system` Reload Check (`apply_sysctl`):** Verifies `sysctl --system` exit code so failed kernel parameter reloads are reported instead of silently succeeding.
- **Unified Non-Abortive `--reset` & Complete `--status` Output:** Propagates `reset_all` exit status cleanly, guards `${SUDO_USER:-${USER:-root}}` under `set -u`, and explicitly reports `firewalld: inactive` when the daemon is stopped.
- **GTK4 / Libadwaita GUI Polish:** Relies natively on `Adw.StyleManager` without blocking `gsettings` startup overrides, instantiates `Adw.Toast` on the GLib main loop, disables `refresh_btn` while busy, and passes `stdin=DEVNULL` when no stdin payload is used.

## v0.7.0 - 2026-12-17
- **Non-Abortive Module Execution (`try_module` + `GLOBAL_OK`):** Prevents `set -e` from silently aborting mid-run when a single module fails, ensuring remaining modules run, warnings are reported, and exit code `1` is returned cleanly.
- **Atomic Drop-In Writes (`write_dropin`):** Writes configuration files via `mktemp` in the target directory followed by `chmod 0644` and atomic `mv -f` to prevent truncated files in `/etc`.
- **Strict CLI Option & Module Validation (`--profile`, `--skip`):** Validates missing option arguments prior to `shift 2` and warns on unknown module names passed to `--skip`.
- **Modern TCP Baseline (`net.ipv4.tcp_timestamps`):** Removed `net.ipv4.tcp_timestamps = 0` from the `sysctl` baseline to preserve PAWS sequence-number protection and accurate RTT estimation on modern kernels (aligned with KSPP and secureblue).
- **Exact Literal `sysctl` Key Matching & Cleanup:** Replaces unescaped regex `grep` with exact `awk` key comparison, scopes `cur` locally, moves `_rollback_fw_start` to top level, adds a reboot notice for `modprobe` blacklists on `--reset`, guards `${SUDO_USER:-${USER:-root}}` under `set -u`, and explicitly reports `firewalld: inactive` in `--status`.

## v0.6.12 - 2026-12-17
- **Guarded `firewalld` Stop/Disable Behind `fw_ok=true` (`--reset`):** Ensures `systemctl stop` and `systemctl disable` only execute once all zone and service restorations succeed, keeping `firewalld` active for retries if any rule restoration fails.
- **Explicit Warning on Failed `enable` Rollback (`apply_firewall`):** Logs an explicit warning if reverting `systemctl disable` fails after a `systemctl start` error.

## v0.6.11 - 2026-12-17
- **Retry-Safe `firewalld` Stop/Disable in `--reset`:** Only stops or disables `firewalld.service` (`WAS_ACTIVE=false` / `WAS_ENABLED=false`) after all zone and service restorations succeed (`fw_ok=true`), keeping the daemon running if a retry is needed.
- **Atomic `enable` + `start` Handling (`apply_firewall`):** Splits `systemctl enable` and `systemctl start` so a start failure automatically reverts `systemctl enable` when `firewalld` was previously disabled.
- **Failed `sysctl` Key Retention on `strict` -> `balanced` Downgrade:** Retains reversible `strict`-exclusive keys in `/etc/immutable-shield-sysctl.state` with a warning if `sysctl -w` fails during profile downgrade so a subsequent `--reset` can retry restoring them.

## v0.6.10 - 2026-12-17
- **Decoupled `firewalld` Unit State Restoration (`--reset`):** Ensures `firewalld.service` enablement and active state (`WAS_ENABLED` / `WAS_ACTIVE`) are always restored during `--reset` even if an individual zone or service rule fails to restore, while still preserving `/etc/immutable-shield-fw.state` on any error.
- **AppStream MetaInfo Release Synchronization:** Added `0.6.10` release metadata to `gui/io.github.d0s1s.ImmutableShield.metainfo.xml`.

## v0.6.9 - 2026-12-17
- **Symmetric `firewalld` Service Enable/Start Restoration (`--reset`):** Explicitly runs `systemctl enable` and `systemctl start` when `WAS_ENABLED=true` or `WAS_ACTIVE=true` (in addition to `disable`/`stop` when `false`), verifying exit codes so manually stopped services are also restored cleanly.
- **Verified Rollback on Service Query Failure (`apply_firewall`):** Reverts `firewalld.service` enablement/activation even when reapplying over an existing backup file, checking `systemctl` return codes and preserving newly created backup snapshots if rollback fails.

## v0.6.8 - 2026-12-17
- **Legacy Single-Line + Multi-Zone Firewall Backup Compatibility:** Uses `head -n1` and `grep -m1 "^ZONE="` when reading `/etc/immutable-shield-fw.state` during `--reset`, preventing `ZONE_SVCS_*` lines from concatenating onto legacy `v0.2.0` zone backups.
- **Atomic `firewalld` Service Rollback on Query Failure:** Reverts `firewalld.service` enablement/activation immediately if initial zone or service queries fail prior to writing the backup state file.

## v0.6.7 - 2026-12-17
- **Initial `firewalld` Service State Restoration (`--reset`):** Records whether `firewalld.service` was originally enabled or active prior to hardening and stops/disables it during `--reset` if it was originally inactive or disabled.
- **Partial `sysctl` Rollback Retention:** Retains failed reversible `sysctl` keys in `/etc/immutable-shield-sysctl.state` and exits non-zero if `sysctl -w` fails during `--reset`, while cleanly ignoring one-way kernel parameters that require a reboot.

## v0.6.6 - 2026-12-17
- **Strict Initial `firewalld` Query Validation:** Fails fast without writing `/etc/immutable-shield-fw.state` if `firewall-cmd --get-default-zone` or `--list-services` fails, preventing false fallback values (`lax` / empty services).
- **Accurate `firewall-cmd --query-service` Exit Handling:** Distinguishes `rc=1` (service absent) from `rc>1` (daemon/CLI error) during both apply and `--reset`.
- **Non-Zero Exit Propagation & Snapshot Preservation on Reset Failure:** Preserves `/etc/immutable-shield-fw.state` if `firewall-cmd` is missing during `--reset` and returns exit code `1` if any `firewalld`, `sysctl`, or `dconf` reset step fails.

## v0.6.5 - 2026-12-17
- **Strict `firewalld` Service Removal & Reset Error Checking:** Verifies exit codes when removing active services during `apply_firewall()` and when restoring services, default zone, and reloading `firewalld` during `--reset`—reporting real failures and preserving `/etc/immutable-shield-fw.state` for retry if any step fails.

## v0.6.4 - 2026-12-17
- **Strictly Read-Only `--reset --dry-run`:** Ensures legacy `v0.6.0` firewall state migration in `reset_all()` only executes when `DRY_RUN=false`, guaranteeing zero filesystem mutations during dry-run previews.

## v0.6.3 - 2026-12-17
- **Clean `strict` -> `balanced` `sysctl` Downgrade:** Restores `strict`-exclusive kernel parameters (`bpf_jit_harden`, `perf_event_paranoid`, `split_lock_mitigate`, etc.) to their pre-hardening values via `sysctl -w` when switching back from `strict` to `balanced`.
- **Legacy `v0.6.0` Firewall Migration in `--reset`:** Ensures `reset_all()` migrates legacy `TARGET_ZONE` / `SERVICES` backup files to the multi-zone `ZONE_SVCS_*` format before restoring services.

## v0.6.2 - 2026-12-17
- **Per-Key `sysctl` State Capture:** Snapshots pre-hardening `sysctl` values individually per parameter key rather than once per file, capturing `strict`-only parameters when upgrading from `balanced` to `strict`.
- **Automatic `v0.6.0` Firewall State Migration:** Migrates legacy `TARGET_ZONE` / `SERVICES` entries in `/etc/immutable-shield-fw.state` to the multi-zone `ZONE_SVCS_*` format when switching profiles after an upgrade.

## v0.6.1 - 2026-12-17
- **Multi-Zone `firewalld` Rollback:** Snapshots original permanent services across all modified zones (`public` and `drop`) so `--reset` restores every zone cleanly after profile switches.
- **Explicit Reversible `sysctl` Restoration (`--reset`):** Saves pre-hardening `sysctl` values and restores them via `sysctl -w` on `--reset` (while warning on one-way parameters requiring reboot).
- **Existing `dconf` Profile Compatibility:** Appends `system-db:local` when `/etc/dconf/profile/user` already exists without it, removing only the added entry on `--reset`.
- **Post-Operation GUI Status Refresh:** Releases the UI concurrency lock (`busy`) prior to triggering `refresh_status()`.

## v0.6.0 - 2026-12-17
- **Hardened Flatpak + `pkexec` Execution:** Passes the bundled `harden.sh` via `stdin` with embedded SHA-256 digest verification and runs it through a restricted temporary file descriptor on the host, eliminating user-writable `~/.cache` staging prior to privilege elevation.
- **Complete `firewalld` & `dconf` Rollback (`--reset`):** Saves and restores original permanent firewall services alongside the default zone, checks real `firewall-cmd` exit codes instead of masking errors, and removes `/etc/dconf/profile/user` when managed by `immutable-shield`.
- **OpenSSH Directive Precedence:** Installs SSH rules at `/etc/ssh/sshd_config.d/00-immutable-shield.conf` (migrating away from `99-`) so restrictions take precedence over later drop-ins.
- **One-Way Kernel `sysctl` Notice:** Explicitly warns on `--reset` when one-way kernel parameters (`kexec_load_disabled`, `unprivileged_bpf_disabled`) remain locked until reboot.
- **UI Concurrency Lock & AppStream Metadata:** Disables action buttons during active operations to prevent race conditions, adds desktop portal / `gsettings` dark theme support, and ships AppStream MetaInfo (`io.github.d0s1s.ImmutableShield.metainfo.xml`).

## v0.5.0 - 2026-12-16
- **Native GTK4 / Libadwaita GUI (`gui/`):** Point-and-click graphical interface for `immutable-shield` with automatic dark/light theme support, profile switching (`balanced` / `strict`), per-module toggles, `--dry-run` preview, and one-click apply/reset via native `pkexec` authentication.
- **Pre-built Flatpak Bundle (`immutable-shield.flatpak`):** Single-file Flatpak bundle for one-click installation via Bazaar / GNOME Software (`flatpak install --user -y ./immutable-shield.flatpak`).
- **Complete MAC Posture Audit (`--status`):** Accurately detects both **SELinux** (`/sys/fs/selinux` mountpoint state: Enforcing / Permissive / not active) and **AppArmor** alongside Secure Boot, Kernel Lockdown, `split_lock_mitigate`, `firewalld`, local privilege/Polkit rules, and Flatpak permissions.

## v0.4.0 - 2026-12-16
- **Generic Immutable Desktop Scope:** Documented and structured for any `bootc` / OSTree immutable desktop (Bluefin Dakota, Bluefin Classic, Fedora Silverblue/Kinoite, Bazzite, GNOME OS), with **Bluefin Dakota** as the primary tested platform.
- **Split-Lock Mitigation Enforcement (`--profile strict`):** Explicitly sets `kernel.split_lock_mitigate = 1` in `strict` mode to restore bus-lock DoS protection on gaming kernels, while leaving `balanced` untouched for gaming compatibility.

## v0.3.0 - 2026-12-16
- **Opt-in USB Lock Protection (`--lock-usb-on-lock`):** Configures GNOME `dconf` (`usb-protection=true`, `usb-protection-level='lockscreen'`) to block new USB devices while the screen is locked.
- **Graceful Yama LSM Handling:** Logs an `[INFO]` notice when running `--profile strict` on kernels without Yama LSM active (e.g., Dakota/OGC), and reports `yama.ptrace_scope: not available in kernel` in `--status`.
- **Local Privilege & Polkit Audit (`--status`):** Displays active user groups and scans `/etc/polkit-1/rules.d/` for custom passwordless privilege escalation rules.

## v0.2.0 - 2026-12-16
- **Kernel Lockdown & MAC Telemetry (`--status`):** Added Secure Boot, Kernel Lockdown mode (`none`/`integrity`/`confidentiality`), and AppArmor state reporting.
- **Original Firewall Zone Restoration (`--reset`):** Saves the pre-existing `firewalld` default zone (e.g., `lax` or `FedoraWorkstation`) and restores it on `--reset`.
- **Selective Module Skipping (`--skip`):** Added `--skip <modules>` flag to exclude specific layers (`sysctl,network,modprobe,ssh,coredump,gnome,firewall`).

## v0.1.0 - 2026-12-16
- **Initial Release:** Modular, opt-in, and 100% reversible `/etc`-only hardening baseline (`balanced` and `strict` profiles) with `--dry-run` preview, `--status` posture check, and `--reset` rollback.
