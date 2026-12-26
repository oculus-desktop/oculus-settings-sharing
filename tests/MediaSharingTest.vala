/*
 * SPDX-License-Identifier: GPL-2.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 */

/* Media streaming: rygel.conf in a temporary folder, the page driven as a person would, and a fake
 * gnome-settings-daemon on a private session bus in place of the one that starts rygel. */

[CCode (cname = "g_assert_cmpint", cheader_filename = "glib.h")]
extern void assert_cmpint64 (int64 n1, CompareOperator cmp, int64 n2);

[DBus (name = "org.gnome.SettingsDaemon.Sharing")]
public class FakeSharing : Object {
    public string current_network { owned get; set; default = "home-uuid"; }

    private string[] log = {};
    private Sharing.Backend.SharingDBusInterface.SharingNetwork[] shared = {};

    [DBus (visible = false)]
    public string[] calls () {
        lock (log) {
            return log;
        }
    }

    [DBus (visible = false)]
    public void forget () {
        lock (log) {
            log = {};
        }
    }

    [DBus (visible = false)]
    public void share_on (string uuid) {
        lock (log) {
            shared = {};
            if (uuid != "") {
                shared += Sharing.Backend.SharingDBusInterface.SharingNetwork () {
                    uuid = uuid, network_name = "Network", carrier_type = "802-3-ethernet"
                };
            }
        }
    }

    public void enable_service (string service_name) throws Error {
        lock (log) {
            log += "enable " + service_name;
        }
    }

    public void disable_service (string service_name, string network) throws Error {
        lock (log) {
            log += "disable %s %s".printf (service_name, network);
        }
    }

    public Sharing.Backend.SharingDBusInterface.SharingNetwork[] list_networks (string service_name) throws Error {
        lock (log) {
            return shared;
        }
    }
}

private delegate bool Condition ();

private FakeSharing fake;
private string config_path;

private void wait_for (Condition condition) {
    var deadline = get_monotonic_time () + 5 * TimeSpan.SECOND;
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

private bool has_label (Gtk.Widget widget, string text) {
    foreach (unowned var label in find_all<Gtk.Label> (widget)) {
        if (label.label == text) {
            return true;
        }
    }

    return false;
}

private KeyFile saved () {
    var file = new KeyFile ();
    try {
        file.load_from_file (config_path, KeyFileFlags.NONE);
    } catch (Error e) {
        error (e.message);
    }
    return file;
}

/* Each case starts with no rygel.conf, nothing shared and a daemon that has heard nothing */
private bool is_up = false;

private void config_up (void* fixture) {
    FileUtils.remove (config_path);
    fake.share_on ("");
    fake.forget ();
    is_up = true;
}

private void config_down (void* fixture) {
    /* GLib also calls this for a case that a filtered run leaves out, which was never set up */
    if (!is_up) {
        return;
    }
    is_up = false;
    FileUtils.remove (config_path);
}

private void test_new_config () {
    var config = new Sharing.Backend.RygelConfigFile ();
    assert_cmpstr (config.get_media_type_folder ("music"), CompareOperator.EQ, "@MUSIC@");
    assert_cmpstr (config.get_media_type_folder ("videos"), CompareOperator.EQ, "@VIDEOS@");
    assert_cmpstr (config.get_media_type_folder ("pictures"), CompareOperator.EQ, "@PICTURES@");
    assert_cmpstr (config.get_media_type_folder ("books"), CompareOperator.EQ, "");
    assert_true (config.get_media_type_enabled ("music"));
    assert_false (FileUtils.test (config_path, EXISTS));
    assert_true (config.save ());

    try {
        /* A fixed port, so that the firewall rule matches */
        assert_cmpint (saved ().get_integer ("general", "port"), CompareOperator.EQ, 8200);
        assert_false (saved ().get_boolean ("Tracker", "strict-sharing"));
    } catch (Error e) {
        error (e.message);
    }
}

private void test_changes_are_kept () {
    var config = new Sharing.Backend.RygelConfigFile ();
    config.set_media_type_folder ("videos", "/srv/films");
    config.set_media_type_enabled ("pictures", false);
    assert_true (config.save ());

    var reloaded = new Sharing.Backend.RygelConfigFile ();
    assert_cmpstr (reloaded.get_media_type_folder ("videos"), CompareOperator.EQ, "/srv/films");
    assert_cmpstr (reloaded.get_media_type_folder ("music"), CompareOperator.EQ, "@MUSIC@");
    assert_false (reloaded.get_media_type_enabled ("pictures"));
    assert_true (reloaded.get_media_type_enabled ("videos"));
}

private void test_broken_config_is_not_overwritten () {
    try {
        FileUtils.set_contents (config_path, "not a key file\n");
    } catch (Error e) {
        error (e.message);
    }

    Test.expect_message ("com.oculusdesktop.settings.sharing", LogLevelFlags.LEVEL_WARNING, "*Loading configuration file*failed*");
    var config = new Sharing.Backend.RygelConfigFile ();
    config.set_media_type_enabled ("music", true);
    assert_false (config.get_media_type_enabled ("music"));
    Test.expect_message ("com.oculusdesktop.settings.sharing", LogLevelFlags.LEVEL_WARNING, "*wasn't valid*");
    assert_false (config.save ());
    Test.assert_expected_messages ();

    try {
        string contents;
        FileUtils.get_contents (config_path, out contents);
        assert_cmpstr (contents, CompareOperator.EQ, "not a key file\n");
    } catch (Error e) {
        error (e.message);
    }
}

private void test_shared_on_this_network () {
    var manager = new Sharing.Backend.RygelStartupManager ();
    assert_false (manager.get_service_enabled ());
    /* Shared somewhere else is not shared here */
    fake.share_on ("cafe-uuid");
    assert_false (manager.get_service_enabled ());
    fake.share_on ("home-uuid");
    assert_true (manager.get_service_enabled ());
}

private void test_page () {
    var page = new Sharing.Widgets.DLNAPage ();
    var status = find_all<Gtk.Switch> (page)[0];
    assert_false (status.active);
    assert_true (has_label (page, "Media libraries are currently unshared and can't be streamed to other devices."));
    assert_true (has_label (page, Environment.get_user_special_dir (UserDirectory.MUSIC)));

    var before = fake.calls ().length;
    status.active = true;
    wait_for (() => fake.calls ().length == before + 1);
    assert_cmpstr (fake.calls ()[before], CompareOperator.EQ, "enable rygel");
    /* rygel needs its file before it starts */
    assert_true (FileUtils.test (config_path, EXISTS));
    assert_cmpstr (page.status, CompareOperator.EQ, "Enabled");

    status.active = false;
    wait_for (() => fake.calls ().length == before + 2);
    assert_cmpstr (fake.calls ()[before + 1], CompareOperator.EQ, "disable rygel home-uuid");
    assert_cmpstr (page.status, CompareOperator.EQ, "Disabled");

    /* Music, videos, pictures */
    var checks = find_all<Gtk.CheckButton> (page);
    assert_cmpint (checks.length, CompareOperator.EQ, 3);
    assert_true (checks[1].active);
    checks[1].active = false;
    try {
        assert_false (saved ().get_boolean ("Tracker", "share-videos"));
        assert_true (saved ().get_boolean ("Tracker", "share-music"));
    } catch (Error e) {
        error (e.message);
    }

    fake.share_on ("home-uuid");
    assert_true (find_all<Gtk.Switch> (new Sharing.Widgets.DLNAPage ())[0].active);
}

/* A session bus of the test's own and no system bus: the real ones are never used.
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
    Environment.set_variable ("DBUS_SYSTEM_BUS_ADDRESS", "unix:path=/nonexistent/system-bus", true);
}

int main (string[] args) {
    /* Before GLib reads the XDG folders, so that the person's own rygel.conf is never touched */
    string dir;
    try {
        dir = DirUtils.make_tmp ("sharing-test-XXXXXX");
        FileUtils.set_contents (Path.build_filename (dir, "user-dirs.dirs"),
            "XDG_MUSIC_DIR=\"$HOME/Music\"\nXDG_VIDEOS_DIR=\"$HOME/Videos\"\nXDG_PICTURES_DIR=\"$HOME/Pictures\"\n");
    } catch (Error e) {
        error (e.message);
    }
    Environment.set_variable ("XDG_CONFIG_HOME", dir, true);
    config_path = Path.build_filename (dir, "rygel.conf");

    Test.init (ref args);
    start_bus ();
    Log.set_always_fatal (LogLevelFlags.LEVEL_ERROR | LogLevelFlags.LEVEL_CRITICAL);
    if (!Gtk.init_check ()) {
        return 77;
    }
    Adw.init ();

    DBusConnection bus;
    try {
        bus = Bus.get_sync (BusType.SESSION);
    } catch (Error e) {
        error (e.message);
    }
    bus.exit_on_close = false;

    /* The program asks the daemon with blocking calls, so the fake answers from a thread of its own */
    fake = new FakeSharing ();
    var context = new MainContext ();
    var loop = new MainLoop (context);
    var ready = 0;
    var service = new Thread<void> ("sharing", () => {
        context.push_thread_default ();
        try {
            bus.register_object (Sharing.Backend.SharingDBusInterface.OBJECT_PATH, fake);
            bus.call_sync ("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "RequestName",
                new Variant ("(su)", Sharing.Backend.SharingDBusInterface.SERVICE_NAME, 0), null,
                DBusCallFlags.NONE, -1);
        } catch (Error e) {
            error (e.message);
        }
        AtomicInt.set (ref ready, 1);
        loop.run ();
    });
    while (AtomicInt.get (ref ready) == 0) {
        Thread.usleep (1000);
    }

    var config = new TestSuite ("rygel-config");
    config.add (new TestCase ("new", config_up, (fixture) => test_new_config (), config_down));
    config.add (new TestCase ("kept", config_up, (fixture) => test_changes_are_kept (), config_down));
    config.add (new TestCase ("broken", config_up, (fixture) => test_broken_config_is_not_overwritten (), config_down));
    TestSuite.get_root ().add_suite ((owned) config);
    var startup = new TestSuite ("rygel-startup");
    startup.add (new TestCase ("this-network", config_up, (fixture) => test_shared_on_this_network (), config_down));
    TestSuite.get_root ().add_suite ((owned) startup);
    var dlna = new TestSuite ("dlna");
    dlna.add (new TestCase ("page", config_up, (fixture) => test_page (), config_down));
    TestSuite.get_root ().add_suite ((owned) dlna);
    var result = Test.run ();

    loop.quit ();
    service.join ();
    FileUtils.remove (Path.build_filename (dir, "user-dirs.dirs"));
    DirUtils.remove (dir);
    return result;
}
