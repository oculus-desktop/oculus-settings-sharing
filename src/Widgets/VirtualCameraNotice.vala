/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop Project
 */

/* Shown while Secure Boot keeps the virtual camera driver (v4l2loopback) from loading. Its signing key is approved
 * once, the same way as for the other bundled drivers: os-image's oculus-nvidia-mok queues it and reports the state. */
public class Sharing.Widgets.VirtualCameraNotice : Gtk.Box {
    private const string STATUS_PATH = "/run/oculus/mok-status.json";
    private const string HELPER = "/usr/libexec/oculus-nvidia-mok";
    private const string CAMERA_TOOL = "/usr/bin/v4l2loopback-ctl";
    // Fixed and public on purpose; keep in sync with os-image's oculus-nvidia-mok
    private const string MOK_PASSWORD = "universalblue";

    private Gtk.Box content;
    private Gtk.Label message_label;
    private Gtk.Button approve_button;
    private FileMonitor? monitor = null;

    construct {
        message_label = new Gtk.Label ("") {
            hexpand = true,
            wrap = true,
            xalign = 0
        };

        approve_button = new Gtk.Button.with_label (_("Approve…")) {
            valign = CENTER
        };
        approve_button.clicked.connect (() => approve.begin ());

        content = new Gtk.Box (HORIZONTAL, 12) {
            hexpand = true,
            margin_top = 12,
            margin_bottom = 12,
            margin_start = 12,
            margin_end = 12,
            visible = false
        };
        content.append (new Gtk.Image.from_icon_name ("dialog-warning-symbolic"));
        content.append (message_label);
        content.append (approve_button);
        append (content);

        try {
            monitor = File.new_for_path (STATUS_PATH).monitor_file (NONE);
            monitor.changed.connect (() => refresh ());
        } catch (Error e) {
            debug ("Cannot monitor %s: %s", STATUS_PATH, e.message);
        }

        refresh ();
    }

    private void refresh () {
        string status = "";
        try {
            FileUtils.get_contents (STATUS_PATH, out status);
        } catch (Error e) {
            debug ("No Secure Boot status: %s", e.message);
        }

        var missing = "\"key\":\"missing\"" in status;
        var queued = "\"key\":\"queued\"" in status;
        content.visible = FileUtils.test (CAMERA_TOOL, EXISTS) && (missing || queued);
        approve_button.visible = missing;
        message_label.label = queued
            ? _("Virtual Camera needs approval. Restart, choose “Enroll MOK” on the blue screen and enter the password %s.").printf (MOK_PASSWORD)
            : _("Virtual Camera needs approval before apps can use it, because this computer has Secure Boot turned on.");
    }

    private async void approve () {
        approve_button.sensitive = false;
        try {
            var process = new Subprocess (SubprocessFlags.STDOUT_SILENCE, "pkexec", HELPER, "enroll");
            yield process.wait_async ();
        } catch (Error e) {
            warning ("Could not queue the key: %s", e.message);
        }

        approve_button.sensitive = true;
        refresh ();
    }
}
