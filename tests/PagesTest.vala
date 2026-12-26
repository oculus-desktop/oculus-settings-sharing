/*
 * SPDX-License-Identifier: GPL-2.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 */

/* The Bluetooth and Remote Desktop pages, the Secure Boot notice and the plug itself. Settings are kept in memory,
 * the password in a temporary keyring file, openssl and pkexec are scripts, and systemd and AccountsService are
 * fakes on a private bus that stands in for the system bus too. */

[CCode (cname = "g_assert_cmpint", cheader_filename = "glib.h")]
extern void assert_cmpint64 (int64 n1, CompareOperator cmp, int64 n2);

[DBus (name = "org.freedesktop.systemd1.Manager")]
public class FakeSystemd : Object {
    private string[] log = {};
    [DBus (visible = false)]
    public bool fail = false;

    [DBus (visible = false)]
    public string[] calls () {
        return log;
    }

    [DBus (visible = false)]
    public void forget () {
        log = {};
    }

    private void record (string call) throws Error {
        if (fail) {
            throw new IOError.FAILED ("systemd said no");
        }
        log += call;
    }

    public void enable_unit_files (string[] files, bool runtime, bool force) throws Error {
        record ("enable " + string.joinv (",", files));
    }

    public void disable_unit_files (string[] files, bool runtime) throws Error {
        record ("disable " + string.joinv (",", files));
    }

    public void reload () throws Error {
        record ("reload");
    }

    public void restart_unit (string name, string mode) throws Error {
        record ("restart " + name);
    }

    public void stop_unit (string name, string mode) throws Error {
        record ("stop " + name);
    }
}

[DBus (name = "org.freedesktop.Accounts")]
public class FakeAccounts : Object {
    public ObjectPath find_user_by_name (string name) throws Error {
        return new ObjectPath ("/org/freedesktop/Accounts/User1000");
    }
}

[DBus (name = "org.freedesktop.Accounts.User")]
public class FakeUser : Object {
    public int password_mode { get; set; default = 0; }
}

private delegate bool Condition ();

private FakeSystemd systemd;
private FakeUser user;
private string dir;

/* "certificate" in Base64, so its fingerprint is the SHA-256 of that word */
private const string PEM = "-----BEGIN CERTIFICATE-----\nY2VydGlmaWNhdGU=\n-----END CERTIFICATE-----\n";

private void wait_for (Condition condition) {
    var deadline = get_monotonic_time () + 10 * TimeSpan.SECOND;
    while (!condition ()) {
        assert_cmpint64 (get_monotonic_time (), CompareOperator.LT, deadline);
        if (!MainContext.default ().iteration (false)) {
            Thread.usleep (1000);
        }
    }
}

private T[] find_all<T> (Gtk.Widget widget) {
    T[] found = {};
    if (widget.get_type ().is_a (typeof (T))) {
        found += (T) widget;
    }

    for (var child = widget.get_first_child (); child != null; child = child.get_next_sibling ()) {
        foreach (var match in find_all<T> (child)) {
            found += match;
        }
    }

    return found;
}

/* The first visible-or-not label whose text contains this */
private Gtk.Label? label_with (Gtk.Widget widget, string text) {
    foreach (unowned var label in find_all<Gtk.Label> (widget)) {
        if (text in label.label) {
            return label;
        }
    }

    return null;
}

private Gtk.Button button_with (Gtk.Widget widget, string text) {
    foreach (unowned var button in find_all<Gtk.Button> (widget)) {
        if (button.label == text) {
            return button;
        }
    }

    assert_not_reached ();
}

private void write_script (string name, string body) {
    var path = Path.build_filename (dir, "bin", name);
    try {
        FileUtils.set_contents (path, "#!/bin/sh\n" + body);
    } catch (Error e) {
        error (e.message);
    }
    FileUtils.chmod (path, 0700);
}

private string contents_of (string path) {
    try {
        string contents;
        FileUtils.get_contents (path, out contents);
        return contents;
    } catch (Error e) {
        error (e.message);
    }
}

private void remove_all (string name) {
    try {
        new Subprocess (NONE, "rm", "-rf", Path.build_filename (dir, name)).wait_check ();
    } catch (Error e) {
        error (e.message);
    }
}

/* What the pages look their saved name and password up by */
private Secret.Schema credentials_schema () {
    return new Secret.Schema (
        "org.gnome.RemoteDesktop.RdpCredentials", Secret.SchemaFlags.NONE,
        "credentials", Secret.SchemaAttributeType.STRING
    );
}

/* Each case starts with default settings, nothing saved or made on disk, fakes that have heard nothing and an openssl
 * that works */
private bool is_up = false;

private void page_up (void* fixture) {
    foreach (unowned var id in new string[] {
        "io.elementary.desktop.bluetooth", "org.gnome.desktop.remote-desktop.rdp", "org.gnome.desktop.lockdown",
        "org.gnome.settings-daemon.plugins.power"
    }) {
        var settings = new Settings (id);
        foreach (unowned var key in settings.settings_schema.list_keys ()) {
            settings.reset (key);
        }
    }

    try {
        Secret.password_clear_sync (credentials_schema (), null);
    } catch (Error e) {
        error (e.message);
    }

    DirUtils.create (Path.build_filename (dir, "bin"), 0700);
    write_script ("openssl", """while [ $# -gt 0 ]; do
  case $1 in
    -keyout) echo key > "$2"; shift ;;
    -out) printf '%s' '""" + PEM + """' > "$2"; shift ;;
  esac
  shift
done
""");

    systemd.fail = false;
    systemd.forget ();
    user.password_mode = 0;
    is_up = true;
}

/* As page_up, with a name and password saved, without which Remote Desktop cannot be turned on */
private void saved_up (void* fixture) {
    page_up (fixture);
    try {
        Secret.password_store_sync (
            credentials_schema (), Secret.COLLECTION_DEFAULT, "GNOME Remote Desktop RDP credentials",
            "{'username': <'tester'>, 'password': <'test-only'>}", null
        );
    } catch (Error e) {
        error (e.message);
    }
}

private void page_down (void* fixture) {
    /* GLib also calls this for a case that a filtered run leaves out, which was never set up */
    if (!is_up) {
        return;
    }
    is_up = false;

    foreach (unowned var name in new string[] { "bin", "config", "data", "mok-status.json", "pkexec-args" }) {
        remove_all (name);
    }
}

private void test_bluetooth () {
    var settings = new Settings ("io.elementary.desktop.bluetooth");
    var page = new Sharing.Widgets.BluetoothPage ();
    assert_cmpstr (page.status, CompareOperator.EQ, "Not Available");
    assert_cmpint (page.status_type, CompareOperator.EQ, Switchboard.SettingsPage.StatusType.ERROR);

    settings.set_boolean ("enabled", true);
    wait_for (() => page.status == "Disabled");

    var switches = find_all<Gtk.Switch> (page);
    /* The page's own switch, then "ask before accepting" */
    assert_cmpint (switches.length, CompareOperator.EQ, 2);
    assert_false (switches[0].active);
    assert_true (switches[1].active);
    switches[0].active = true;
    wait_for (() => page.status == "Enabled");
    assert_true (settings.get_boolean ("sharing"));
    assert_cmpstr (page.description, CompareOperator.EQ, "While enabled, Bluetooth devices can send files to Downloads.");

    switches[1].active = false;
    assert_false (settings.get_boolean ("confirm-accept-files"));

    settings.set_boolean ("enabled", false);
    wait_for (() => page.status == "Not Available");
}

private void test_credentials () {
    var page = new Sharing.Widgets.RemoteDesktopPage ();
    var status = find_all<Gtk.Switch> (page)[0];
    var username = find_all<Gtk.Entry> (page)[0];
    var password = find_all<Gtk.PasswordEntry> (page)[0];
    var save = button_with (page, "Save");

    /* Nothing saved: it cannot be turned on yet */
    wait_for (() => page.status == "Disabled");
    assert_false (status.sensitive);
    assert_false (save.sensitive);
    assert_true (page.description.has_prefix ("Choose a user name and password"));
    assert_nonnull (label_with (page, "Made when Remote Desktop is first turned on."));

    username.text = "  ";
    password.text = "test-only";
    assert_false (save.sensitive);
    username.text = " tester ";
    assert_true (save.sensitive);

    save.clicked ();
    wait_for (() => label_with (page, "Saved.") != null);
    assert_cmpstr (password.text, CompareOperator.EQ, "");
    assert_false (save.sensitive);
    assert_true (status.sensitive);

    var again = new Sharing.Widgets.RemoteDesktopPage ();
    wait_for (() => label_with (again, "A password is saved.") != null);
    assert_cmpstr (find_all<Gtk.Entry> (again)[0].text, CompareOperator.EQ, "tester");
    assert_true (find_all<Gtk.Switch> (again)[0].sensitive);
}

private void test_turning_on_and_off () {
    var settings = new Settings ("org.gnome.desktop.remote-desktop.rdp");
    var page = new Sharing.Widgets.RemoteDesktopPage ();
    var status = find_all<Gtk.Switch> (page)[0];
    wait_for (() => status.sensitive);

    systemd.forget ();
    status.active = true;
    wait_for (() => systemd.calls ().length == 3 && page.status == "Enabled" && status.sensitive);
    assert_cmpstr (systemd.calls ()[0], CompareOperator.EQ, "enable gnome-remote-desktop.service");
    assert_cmpstr (systemd.calls ()[1], CompareOperator.EQ, "reload");
    assert_cmpstr (systemd.calls ()[2], CompareOperator.EQ, "restart gnome-remote-desktop.service");
    assert_true (settings.get_boolean ("enable"));
    assert_false (settings.get_boolean ("view-only"));
    assert_false (settings.get_boolean ("negotiate-port"));
    assert_cmpstr (settings.get_string ("screen-share-mode"), CompareOperator.EQ, "extend");

    var data = Path.build_filename (dir, "data", "gnome-remote-desktop");
    assert_cmpstr (settings.get_string ("tls-cert"), CompareOperator.EQ, Path.build_filename (data, "rdp-tls.crt"));
    try {
        var info = File.new_for_path (settings.get_string ("tls-key")).query_info ("unix::mode", NONE);
        assert_cmpuint (info.get_attribute_uint32 ("unix::mode") & 0777, CompareOperator.EQ, 0600);
    } catch (Error e) {
        error (e.message);
    }
    var hex = Checksum.compute_for_string (SHA256, "certificate");
    wait_for (() => label_with (page, "%s:%s:".printf (hex.substring (0, 2), hex.substring (2, 2))) != null);

    systemd.forget ();
    status.active = false;
    wait_for (() => systemd.calls ().length == 3 && status.sensitive);
    assert_cmpstr (systemd.calls ()[0], CompareOperator.EQ, "stop gnome-remote-desktop.service");
    assert_cmpstr (systemd.calls ()[1], CompareOperator.EQ, "disable gnome-remote-desktop.service");
    assert_cmpstr (systemd.calls ()[2], CompareOperator.EQ, "reload");
    assert_false (settings.get_boolean ("enable"));
    assert_cmpstr (page.status, CompareOperator.EQ, "Disabled");

    /* The certificate is kept, so that clients go on recognizing this computer */
    write_script ("openssl", "exit 1\n");
    systemd.forget ();
    status.active = true;
    wait_for (() => systemd.calls ().length == 3 && status.sensitive);
    status.active = false;
    wait_for (() => systemd.calls ().length == 6 && status.sensitive);
}

private void test_failures () {
    var settings = new Settings ("org.gnome.desktop.remote-desktop.rdp");
    var page = new Sharing.Widgets.RemoteDesktopPage ();
    var status = find_all<Gtk.Switch> (page)[0];
    wait_for (() => status.sensitive);

    systemd.fail = true;
    Test.expect_message ("com.oculusdesktop.settings.sharing", LogLevelFlags.LEVEL_WARNING, "*Unable to start Remote Desktop*");
    status.active = true;
    wait_for (() => label_with (page, "systemd said no") != null && status.sensitive);
    Test.assert_expected_messages ();
    assert_false (settings.get_boolean ("enable"));
    assert_false (status.active);
    assert_cmpstr (page.status, CompareOperator.EQ, "Disabled");
    systemd.fail = false;

    /* No certificate and openssl fails: the server is not started */
    write_script ("openssl", "exit 1\n");
    settings.set_string ("tls-cert", "");
    systemd.forget ();
    Test.expect_message ("com.oculusdesktop.settings.sharing", LogLevelFlags.LEVEL_WARNING, "*Unable to start Remote Desktop*");
    status.active = true;
    wait_for (() => !status.active && status.sensitive);
    Test.assert_expected_messages ();
    assert_cmpint (systemd.calls ().length, CompareOperator.EQ, 0);
    assert_false (settings.get_boolean ("enable"));
}

private void test_when_shown () {
    var settings = new Settings ("org.gnome.desktop.remote-desktop.rdp");
    var lockdown = new Settings ("org.gnome.desktop.lockdown");
    var power = new Settings ("org.gnome.settings-daemon.plugins.power");

    var page = new Sharing.Widgets.RemoteDesktopPage ();
    var window = new Gtk.Window () { child = page };
    window.present ();
    var host = Environment.get_host_name ().split (".")[0];
    wait_for (() => label_with (page, host + ".local") != null);
    assert_false (", port" in label_with (page, host + ".local").label);
    assert_null (label_with (page, "lock screen is turned off"));
    window.destroy ();

    lockdown.set_boolean ("disable-lock-screen", true);
    user.password_mode = 2;
    settings.set_value ("port", new Variant.uint16 (3390));
    page = new Sharing.Widgets.RemoteDesktopPage ();
    window = new Gtk.Window () { child = page };
    window.present ();
    wait_for (() => label_with (page, "Your account has no password") != null);
    var warning_label = label_with (page, "Your account has no password");
    assert_true ("lock screen is turned off" in warning_label.label);
    assert_true (warning_label.visible);
    assert_nonnull (label_with (page, ", port 3390"));

    var awake = find_all<Gtk.CheckButton> (page)[0];
    assert_false (awake.active);
    awake.active = true;
    assert_cmpstr (power.get_string ("sleep-inactive-ac-type"), CompareOperator.EQ, "nothing");
    awake.active = false;
    assert_cmpstr (power.get_string ("sleep-inactive-ac-type"), CompareOperator.EQ, "suspend");
    window.destroy ();
}

private void test_secure_boot_notice () {
    var status_path = Path.build_filename (dir, "mok-status.json");
    var tool = Path.build_filename (dir, "bin", "v4l2loopback-ctl");
    var enrolled = Path.build_filename (dir, "pkexec-args");
    write_script ("pkexec", "echo \"$@\" > '%s'\nprintf '{\"key\":\"queued\"}' > '%s'\n".printf (enrolled, status_path));

    /* No status file: nothing to say */
    var notice = new Sharing.Widgets.VirtualCameraNotice.with_paths (status_path, tool);
    var content = notice.get_first_child ();
    assert_false (content.visible);

    try {
        FileUtils.set_contents (status_path, "{\"key\":\"missing\"}");
    } catch (Error e) {
        error (e.message);
    }
    /* Without the camera tool there is no virtual camera to approve */
    assert_false (new Sharing.Widgets.VirtualCameraNotice.with_paths (status_path, tool).get_first_child ().visible);

    write_script ("v4l2loopback-ctl", "exit 0\n");
    notice = new Sharing.Widgets.VirtualCameraNotice.with_paths (status_path, tool);
    content = notice.get_first_child ();
    var approve = button_with (notice, "Approve…");
    assert_true (content.visible);
    assert_true (approve.visible);
    assert_nonnull (label_with (notice, "Secure Boot turned on"));

    approve.clicked ();
    wait_for (() => !approve.visible && approve.sensitive);
    assert_cmpstr (contents_of (enrolled), CompareOperator.EQ, "/usr/libexec/oculus-nvidia-mok enroll\n");
    assert_true (content.visible);
    assert_nonnull (label_with (notice, "Enroll MOK"));
}

private void test_plug () {
    var plug = new Sharing.Plug ();
    assert_cmpstr (plug.code_name, CompareOperator.EQ, "com.oculusdesktop.settings.sharing");
    assert_true (plug.supported_settings.has_key ("network/share"));

    Gee.TreeMap<string, string>? results = null;
    plug.search.begin ("", (obj, res) => results = plug.search.end (res));
    wait_for (() => results != null);
    assert_cmpint (results.size, CompareOperator.EQ, 4);
    assert_true (results.has_key ("Sharing → Remote Desktop"));

    /* There is no sharing daemon here */
    Test.expect_message ("com.oculusdesktop.settings.sharing", LogLevelFlags.LEVEL_WARNING, "*Getting media server status failed*");
    var widget = plug.get_widget ();
    Test.assert_expected_messages ();
    assert_true (plug.get_widget () == widget);

    var stacks = find_all<Gtk.Stack> (widget);
    assert_cmpstr (stacks[0].visible_child_name, CompareOperator.EQ, "main-container");
    assert_cmpint (find_all<Sharing.Widgets.DLNAPage> (widget).length, CompareOperator.EQ, 1);
    assert_cmpint (find_all<Sharing.Widgets.BluetoothPage> (widget).length, CompareOperator.EQ, 1);
    assert_cmpint (find_all<Sharing.Widgets.RemoteDesktopPage> (widget).length, CompareOperator.EQ, 1);
    var notice = find_all<Sharing.Widgets.VirtualCameraNotice> (widget)[0];
    assert_cmpstr (notice.status_path, CompareOperator.EQ, "/run/oculus/mok-status.json");
    assert_cmpstr (notice.camera_tool, CompareOperator.EQ, "/usr/bin/v4l2loopback-ctl");
}

/* A session bus of the test's own, which stands in for the system bus too: the real ones are never used.
 * Kept until the process ends, when its daemon is stopped with it */
TestDBus private_bus;

void start_bus () {
    var x11 = Environment.get_variable ("DISPLAY");
    var wayland = Environment.get_variable ("WAYLAND_DISPLAY");
    private_bus = new TestDBus (TestDBusFlags.NONE);
    private_bus.add_service_dir ("/usr/share/dbus-1/services"); // as any session bus has
    private_bus.up (); // which forgets the display
    if (x11 != null) {
        Environment.set_variable ("DISPLAY", x11, true);
    }
    if (wayland != null) {
        Environment.set_variable ("WAYLAND_DISPLAY", wayland, true);
    }
    Environment.set_variable ("DBUS_SYSTEM_BUS_ADDRESS", private_bus.get_bus_address (), true);
}

int main (string[] args) {
    /* All before GLib reads them, so that nothing of the person's own is touched */
    try {
        dir = DirUtils.make_tmp ("sharing-pages-XXXXXX");
    } catch (Error e) {
        error (e.message);
    }
    Environment.set_variable ("XDG_CONFIG_HOME", Path.build_filename (dir, "config"), true);
    Environment.set_variable ("XDG_DATA_HOME", Path.build_filename (dir, "data"), true);
    Environment.set_variable ("PATH", Path.build_filename (dir, "bin") + ":" + Environment.get_variable ("PATH"), true);
    Environment.set_variable ("SECRET_BACKEND", "file", true);
    Environment.set_variable ("SECRET_FILE_TEST_PATH", Path.build_filename (dir, "keyring"), true);
    Environment.set_variable ("SECRET_FILE_TEST_PASSWORD", "test-only", true);

    Test.init (ref args);
    start_bus ();
    Log.set_always_fatal (LogLevelFlags.LEVEL_ERROR | LogLevelFlags.LEVEL_CRITICAL);
    if (!Gtk.init_check ()) {
        DirUtils.remove (dir);
        return 77;
    }
    Adw.init ();

    systemd = new FakeSystemd ();
    user = new FakeUser ();
    try {
        var bus = Bus.get_sync (BusType.SESSION);
        bus.exit_on_close = false;
        bus.register_object ("/org/freedesktop/systemd1", systemd);
        bus.register_object ("/org/freedesktop/Accounts", new FakeAccounts ());
        bus.register_object ("/org/freedesktop/Accounts/User1000", user);
        foreach (unowned var name in new string[] { "org.freedesktop.systemd1", "org.freedesktop.Accounts" }) {
            bus.call_sync ("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "RequestName",
                new Variant ("(su)", name, 0), null, DBusCallFlags.NONE, -1);
        }
    } catch (Error e) {
        error (e.message);
    }

    var pages = new TestSuite ("pages");
    pages.add (new TestCase ("bluetooth", page_up, (fixture) => test_bluetooth (), page_down));
    pages.add (new TestCase ("secure-boot-notice", page_up, (fixture) => test_secure_boot_notice (), page_down));
    pages.add (new TestCase ("plug", page_up, (fixture) => test_plug (), page_down));
    TestSuite.get_root ().add_suite ((owned) pages);
    var remote = new TestSuite ("remote-desktop");
    remote.add (new TestCase ("credentials", page_up, (fixture) => test_credentials (), page_down));
    remote.add (new TestCase ("on-off", saved_up, (fixture) => test_turning_on_and_off (), page_down));
    remote.add (new TestCase ("failures", saved_up, (fixture) => test_failures (), page_down));
    remote.add (new TestCase ("shown", page_up, (fixture) => test_when_shown (), page_down));
    TestSuite.get_root ().add_suite ((owned) remote);
    var result = Test.run ();

    try {
        new Subprocess (NONE, "rm", "-rf", dir).wait ();
    } catch (Error e) {
        warning (e.message);
    }
    return result;
}
