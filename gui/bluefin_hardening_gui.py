#!/usr/bin/env python3
import os
import hashlib
import subprocess
import threading
import gi

gi.require_version("Gtk", "4.0")
gi.require_version("Adw", "1")
from gi.repository import Adw, GLib, Gtk

APP_ID = "io.github.d0s1s.BluefinHardening"
IN_FLATPAK = os.path.exists("/.flatpak-info")


BUNDLED_SCRIPT = "/app/share/bluefin-hardening/harden.sh"
HOST_PRIV_SCRIPT = "/usr/local/libexec/bluefin-hardening/harden.sh"

def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()

def find_harden_script():
    if IN_FLATPAK and os.path.isfile(BUNDLED_SCRIPT):
        return BUNDLED_SCRIPT
    candidates = [
        os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "harden.sh")),
        HOST_PRIV_SCRIPT,
        "/usr/local/bin/harden.sh",
    ]
    for path in candidates:
        if os.path.isfile(path):
            return path
    return "harden.sh"


class HardeningWindow(Adw.ApplicationWindow):
    def __init__(self, **kwargs):
        super().__init__(**kwargs)
        self.set_title("Bluefin Hardening")
        self.set_default_size(700, 900)
        self.script_path = find_harden_script()
        self.busy = False

        toolbar_view = Adw.ToolbarView()
        header = Adw.HeaderBar()

        self.refresh_btn = Gtk.Button(icon_name="view-refresh-symbolic", tooltip_text="Refresh status")
        self.refresh_btn.connect("clicked", lambda *_: self.refresh_status())
        header.pack_start(self.refresh_btn)

        self.reset_btn = Gtk.Button(label="Reset")
        self.reset_btn.add_css_class("destructive-action")
        self.reset_btn.connect("clicked", self.on_reset_clicked)
        header.pack_end(self.reset_btn)

        toolbar_view.add_top_bar(header)

        toast_overlay = Adw.ToastOverlay()
        self.toast_overlay = toast_overlay

        scrolled = Gtk.ScrolledWindow()
        scrolled.set_policy(Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC)

        clamp = Adw.Clamp(maximum_size=620, margin_top=16, margin_bottom=24, margin_start=12, margin_end=12)
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=18)

        # App Header Banner with Heraldic Shield Icon
        hero = Gtk.Box(
            orientation=Gtk.Orientation.HORIZONTAL,
            spacing=14,
            halign=Gtk.Align.CENTER,
            margin_bottom=4,
        )
        gui_dir = os.path.dirname(os.path.abspath(__file__))
        icon_candidates = [
            os.path.join(gui_dir, f"{APP_ID}.svg"),
            os.path.join(gui_dir, f"{APP_ID}.png"),
            f"/app/share/icons/hicolor/scalable/apps/{APP_ID}.svg",
            f"/app/share/icons/hicolor/128x128/apps/{APP_ID}.png",
            f"/app/share/bluefin-hardening/{APP_ID}.svg",
            f"/app/share/bluefin-hardening/{APP_ID}.png",
        ]
        for icon_path in icon_candidates:
            if os.path.isfile(icon_path):
                pic = Gtk.Picture.new_for_filename(icon_path)
                pic.set_size_request(56, 56)
                pic.set_can_shrink(True)
                hero.append(pic)
                break
        hero_text = Gtk.Box(
            orientation=Gtk.Orientation.VERTICAL,
            spacing=2,
            valign=Gtk.Align.CENTER,
        )
        h_title = Gtk.Label(label="Bluefin Hardening", xalign=0.0)
        h_title.add_css_class("title-2")
        h_sub = Gtk.Label(label="Modular, reversible /etc security baseline", xalign=0.0)
        h_sub.add_css_class("dim-label")
        hero_text.append(h_title)
        hero_text.append(h_sub)
        hero.append(hero_text)
        box.append(hero)

        # Profile Group
        profile_group = Adw.PreferencesGroup(
            title="Hardening Profile",
            description="Choose a reversible /etc baseline tailored to your workflow.",
        )
        self.profile_row = Adw.ComboRow(
            title="Security Profile",
            subtitle="Balanced preserves gaming, VMs & containers; Strict enforces CIS-style limits",
        )
        self.profile_row.set_model(Gtk.StringList.new(["balanced", "strict"]))
        profile_group.add(self.profile_row)
        box.append(profile_group)

        # Modules Group
        modules_group = Adw.PreferencesGroup(
            title="Hardening Modules",
            description="Enable or skip individual system layers.",
        )
        self.module_switches = {}
        modules = [
            ("sysctl", "Kernel & Network Stack (sysctl)", "rp_filter, SYN cookies, kptr_restrict, dmesg_restrict"),
            ("network", "Network Privacy", "Wi-Fi MAC randomization & DNS-over-TLS"),
            ("modprobe", "Kernel Attack Surface (modprobe)", "Blacklist legacy filesystems & uncommon protocols"),
            ("ssh", "SSH Server Hardening", "Key-only authentication & disable root login"),
            ("coredump", "Coredump Protection", "Disable saving process crash memory to disk"),
            ("gnome", "GNOME Desktop Privacy", "Disable telemetry, problem reporting & location"),
            ("firewall", "Firewall (firewalld)", "Switch from lax to public/drop preserving libvirt"),
        ]
        for key, title, subtitle in modules:
            row = Adw.SwitchRow(title=title, subtitle=subtitle)
            row.set_use_markup(False)
            row.set_active(True)
            modules_group.add(row)
            self.module_switches[key] = row
        box.append(modules_group)

        # Extra Options Group
        extra_group = Adw.PreferencesGroup(title="Optional Hardware Protections")
        self.mei_row = Adw.SwitchRow(
            title="Blacklist Intel MEI Modules",
            subtitle="Disable mei_me & mei_wdt (only if not using Intel AMT/vPro)",
        )
        self.usb_row = Adw.SwitchRow(
            title="Block New USB Devices When Locked",
            subtitle="GNOME usb-protection on lockscreen against BadUSB",
        )
        self.mei_row.set_use_markup(False)
        self.usb_row.set_use_markup(False)
        extra_group.add(self.mei_row)
        extra_group.add(self.usb_row)
        box.append(extra_group)

        # Action Buttons
        btn_box = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=12, halign=Gtk.Align.END)
        self.dry_btn = Gtk.Button(label="Preview (Dry-Run)")
        self.dry_btn.connect("clicked", lambda *_: self.run_hardening(dry_run=True))

        self.apply_btn = Gtk.Button(label="Apply Hardening")
        self.apply_btn.add_css_class("suggested-action")
        self.apply_btn.connect("clicked", lambda *_: self.run_hardening(dry_run=False))

        btn_box.append(self.dry_btn)
        btn_box.append(self.apply_btn)
        box.append(btn_box)

        # Output / Status Console
        output_group = Adw.PreferencesGroup(
            title="System Posture and Command Output",
            description="Live output from --status, --dry-run, or apply operations.",
        )
        out_frame = Gtk.Frame()
        out_scroll = Gtk.ScrolledWindow(min_content_height=240)
        self.output_label = Gtk.Label(
            selectable=True,
            xalign=0.0,
            yalign=0.0,
            margin_top=12,
            margin_bottom=12,
            margin_start=12,
            margin_end=12,
        )
        self.output_label.add_css_class("monospace")
        out_scroll.set_child(self.output_label)
        out_frame.set_child(out_scroll)
        output_group.add(out_frame)
        box.append(output_group)

        clamp.set_child(box)
        scrolled.set_child(clamp)
        toast_overlay.set_child(scrolled)
        toolbar_view.set_content(toast_overlay)
        self.set_content(toolbar_view)

        self.refresh_status()

    def set_output(self, text):
        self.output_label.set_text(text)

    def set_busy(self, state):
        self.busy = state
        for btn in (self.refresh_btn, self.reset_btn, self.dry_btn, self.apply_btn):
            btn.set_sensitive(not state)

    def build_host_cmd(self, args, privilege=False):
        if IN_FLATPAK and self.script_path.startswith("/app/") and os.path.isfile(self.script_path):
            with open(self.script_path, "rb") as f:
                script_bytes = f.read()
            digest = sha256_file(self.script_path)
            py_runner = (
                f"import hashlib, os, subprocess, sys, tempfile; "
                f"data = sys.stdin.buffer.read(); "
                f"assert hashlib.sha256(data).hexdigest() == '{digest}', 'SHA256 mismatch'; "
                f"fd, p = tempfile.mkstemp(prefix='bh-', suffix='.sh'); "
                f"os.write(fd, data); os.fchmod(fd, 0o700); os.close(fd); "
                f"rc = subprocess.call(['/usr/bin/bash', p] + sys.argv[1:]); "
                f"os.unlink(p); sys.exit(rc)"
            )
            cmd = ["flatpak-spawn", "--host"]
            if privilege:
                cmd.append("pkexec")
            cmd.extend(["/usr/bin/python3", "-c", py_runner] + args)
            return cmd, script_bytes
        cmd = []
        if IN_FLATPAK:
            cmd.extend(["flatpak-spawn", "--host"])
        if privilege:
            cmd.append("pkexec")
        cmd.extend([self.script_path] + args)
        return cmd, None

    def run_async(self, cmd_info, toast_msg=None, refresh_after=False):
        cmd, stdin_data = cmd_info
        if self.busy:
            return
        self.set_busy(True)
        self.set_output("Running operation...\n\nPlease wait...")

        def worker():
            try:
                run_kwargs = {"capture_output": True}
                if stdin_data is None:
                    run_kwargs["stdin"] = subprocess.DEVNULL
                else:
                    run_kwargs["input"] = stdin_data
                proc = subprocess.run(cmd, **run_kwargs)
                out_s = (proc.stdout or b"").decode("utf-8", errors="replace")
                err_s = (proc.stderr or b"").decode("utf-8", errors="replace")
                clean = out_s + ("\n" + err_s if err_s else "")
                for ansi in ("\033[1;34m", "\033[1;32m", "\033[1;33m", "\033[1;35m", "\033[0m"):
                    clean = clean.replace(ansi, "")
                GLib.idle_add(self.set_output, clean.strip())
                GLib.idle_add(self.set_busy, False)
                if toast_msg and proc.returncode == 0:
                    GLib.idle_add(lambda m=toast_msg: self.toast_overlay.add_toast(Adw.Toast.new(m)))
                elif proc.returncode != 0:
                    GLib.idle_add(lambda: self.toast_overlay.add_toast(Adw.Toast.new("Command exited with errors")))
                if refresh_after and proc.returncode == 0:
                    GLib.idle_add(self.refresh_status)
            except Exception as exc:
                GLib.idle_add(self.set_busy, False)
                GLib.idle_add(self.set_output, f"Execution error: {exc}")

        threading.Thread(target=worker, daemon=True).start()

    def refresh_status(self):
        cmd = self.build_host_cmd(["--status"], privilege=False)
        self.run_async(cmd)

    def run_hardening(self, dry_run=False):
        profile = "balanced" if self.profile_row.get_selected() == 0 else "strict"
        args = ["--profile", profile]

        skipped = [k for k, row in self.module_switches.items() if not row.get_active()]
        if skipped:
            args.extend(["--skip", ",".join(skipped)])
        if self.mei_row.get_active():
            args.append("--blacklist-mei")
        if self.usb_row.get_active():
            args.append("--lock-usb-on-lock")
        if dry_run:
            args.append("--dry-run")

        cmd = self.build_host_cmd(args, privilege=not dry_run)
        msg = "Dry-run preview completed" if dry_run else f"Applied {profile} profile"
        self.run_async(cmd, toast_msg=msg, refresh_after=not dry_run)

    def on_reset_clicked(self, *_):
        dialog = Adw.AlertDialog(
            heading="Reset All Hardening Settings?",
            body="This will remove all drop-in files in /etc and restore your original OS and firewall defaults.",
        )
        dialog.add_response("cancel", "Cancel")
        dialog.add_response("reset", "Reset to Defaults")
        dialog.set_response_appearance("reset", Adw.ResponseAppearance.DESTRUCTIVE)
        dialog.set_default_response("cancel")
        dialog.set_close_response("cancel")

        def on_response(dlg, res):
            choice = dlg.choose_finish(res)
            if choice == "reset":
                cmd = self.build_host_cmd(["--reset"], privilege=True)
                self.run_async(cmd, toast_msg="System defaults restored", refresh_after=True)

        dialog.choose(self, None, on_response)


class HardeningApp(Adw.Application):
    def __init__(self):
        super().__init__(application_id=APP_ID)

    def do_startup(self):
        Adw.Application.do_startup(self)
        style_manager = Adw.StyleManager.get_default()
        scheme = ""
        try:
            cmd = ["gsettings", "get", "org.gnome.desktop.interface", "color-scheme"]
            if os.path.exists("/.flatpak-info"):
                cmd = ["flatpak-spawn", "--host"] + cmd
            res = subprocess.run(cmd, capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=2)
            scheme = res.stdout.strip().strip("'")
        except Exception:
            pass
        if scheme == "prefer-dark":
            style_manager.set_color_scheme(Adw.ColorScheme.FORCE_DARK)
        elif scheme == "prefer-light":
            style_manager.set_color_scheme(Adw.ColorScheme.FORCE_LIGHT)
        else:
            style_manager.set_color_scheme(Adw.ColorScheme.DEFAULT)

    def do_activate(self):
        win = self.props.active_window
        if not win:
            win = HardeningWindow(application=self)
        win.present()


if __name__ == "__main__":
    app = HardeningApp()
    raise SystemExit(app.run(None))
