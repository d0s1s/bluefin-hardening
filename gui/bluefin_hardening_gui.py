#!/usr/bin/env python3
import os
import shutil
import subprocess
import threading
import gi

gi.require_version("Gtk", "4.0")
gi.require_version("Adw", "1")
from gi.repository import Adw, GLib, Gtk

APP_ID = "io.github.d0s1s.BluefinHardening"
IN_FLATPAK = os.path.exists("/.flatpak-info")


def find_harden_script():
    if IN_FLATPAK and os.path.isfile("/app/share/bluefin-hardening/harden.sh"):
        cache_dir = os.path.join(os.path.expanduser("~"), ".cache", "bluefin-hardening")
        os.makedirs(cache_dir, exist_ok=True)
        dst = os.path.join(cache_dir, "harden.sh")
        shutil.copy2("/app/share/bluefin-hardening/harden.sh", dst)
        os.chmod(dst, 0o755)
        return dst
    candidates = [
        os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "harden.sh")),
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
        self.set_default_size(680, 760)
        self.script_path = find_harden_script()

        toolbar_view = Adw.ToolbarView()
        header = Adw.HeaderBar()

        refresh_btn = Gtk.Button(icon_name="view-refresh-symbolic", tooltip_text="Refresh status")
        refresh_btn.connect("clicked", lambda *_: self.refresh_status())
        header.pack_start(refresh_btn)

        reset_btn = Gtk.Button(label="Reset")
        reset_btn.add_css_class("destructive-action")
        reset_btn.connect("clicked", self.on_reset_clicked)
        header.pack_end(reset_btn)

        toolbar_view.add_top_bar(header)

        toast_overlay = Adw.ToastOverlay()
        self.toast_overlay = toast_overlay

        scrolled = Gtk.ScrolledWindow()
        scrolled.set_policy(Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC)

        clamp = Adw.Clamp(maximum_size=620, margin_top=16, margin_bottom=24, margin_start=12, margin_end=12)
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=18)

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
        extra_group.add(self.mei_row)
        extra_group.add(self.usb_row)
        box.append(extra_group)

        # Action Buttons
        btn_box = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=12, halign=Gtk.Align.END)
        dry_btn = Gtk.Button(label="Preview (Dry-Run)")
        dry_btn.connect("clicked", lambda *_: self.run_hardening(dry_run=True))

        apply_btn = Gtk.Button(label="Apply Hardening")
        apply_btn.add_css_class("suggested-action")
        apply_btn.connect("clicked", lambda *_: self.run_hardening(dry_run=False))

        btn_box.append(dry_btn)
        btn_box.append(apply_btn)
        box.append(btn_box)

        # Output / Status Console
        output_group = Adw.PreferencesGroup(
            title="System Posture & Command Output",
            description="Live output from --status, --dry-run, or apply operations.",
        )
        out_frame = Gtk.Frame()
        out_scroll = Gtk.ScrolledWindow(min_content_height=240)
        self.output_view = Gtk.TextView(
            editable=False,
            cursor_visible=False,
            monospace=True,
            top_margin=10,
            bottom_margin=10,
            left_margin=10,
            right_margin=10,
        )
        self.output_buf = self.output_view.get_buffer()
        out_scroll.set_child(self.output_view)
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
        self.output_buf.set_text(text)

    def build_host_cmd(self, args, privilege=False):
        cmd = []
        if IN_FLATPAK:
            cmd.extend(["flatpak-spawn", "--host"])
        if privilege:
            cmd.append("pkexec")
        cmd.extend([self.script_path] + args)
        return cmd

    def run_async(self, cmd, toast_msg=None, refresh_after=False):
        self.set_output("Running: " + " ".join(cmd) + "\n\nPlease wait...")

        def worker():
            try:
                proc = subprocess.run(cmd, capture_output=True, text=True)
                clean = (proc.stdout or "") + ("\n" + proc.stderr if proc.stderr else "")
                for ansi in ("\033[1;34m", "\033[1;32m", "\033[1;33m", "\033[1;35m", "\033[0m"):
                    clean = clean.replace(ansi, "")
                GLib.idle_add(self.set_output, clean.strip())
                if toast_msg and proc.returncode == 0:
                    GLib.idle_add(self.toast_overlay.add_toast, Adw.Toast.new(toast_msg))
                elif proc.returncode != 0:
                    GLib.idle_add(self.toast_overlay.add_toast, Adw.Toast.new("Command exited with errors"))
                if refresh_after and proc.returncode == 0:
                    GLib.idle_add(self.refresh_status)
            except Exception as exc:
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

    def do_activate(self):
        win = self.props.active_window
        if not win:
            win = HardeningWindow(application=self)
        win.present()


if __name__ == "__main__":
    app = HardeningApp()
    raise SystemExit(app.run(None))
