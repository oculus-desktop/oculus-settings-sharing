# Built only for `meson test`
src = meson.project_source_root() / 'src'

media_sharing_test = executable(
    'test-media-sharing',
    'MediaSharingTest.vala',
    src / 'Backend' / 'RygelConfigFile.vala',
    src / 'Backend' / 'RygelStartupManager.vala',
    src / 'Backend' / 'SharingDBusInterface.vala',
    src / 'Widgets' / 'DLNAPage.vala',
    config_file,
    dependencies: [
        dependency('glib-2.0'),
        dependency('gio-2.0'),
        dependency('gobject-2.0'),
        dependency('granite-7'),
        dependency('gtk4'),
        dependency('libadwaita-1'),
        dependency('switchboard-3'),
    ],
    build_by_default: false,
)

# The test stands in for gnome-settings-daemon on the session bus, so it only runs on a bus of its own
dbus_run_session = find_program('dbus-run-session', required: false)
if dbus_run_session.found()
    test('media-sharing', dbus_run_session, args: ['--', media_sharing_test], depends: media_sharing_test)
endif
