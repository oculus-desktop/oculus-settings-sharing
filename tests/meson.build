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

# The test stands in for gnome-settings-daemon on the session bus, and starts a bus of its own for that
dbus_daemon = find_program('dbus-daemon', required: false)
if dbus_daemon.found()
    test('media-sharing', media_sharing_test)
endif

# The other pages, against schemas, secrets, programs and services of their own
test_schemas = gnome.compile_schemas(
    build_by_default: false,
    depend_files: 'test.gschema.xml',
)

pages_test = executable(
    'test-pages',
    'PagesTest.vala',
    src / 'Plug.vala',
    src / 'Backend' / 'RygelConfigFile.vala',
    src / 'Backend' / 'RygelStartupManager.vala',
    src / 'Backend' / 'SharingDBusInterface.vala',
    src / 'Widgets' / 'DLNAPage.vala',
    src / 'Widgets' / 'BluetoothPage.vala',
    src / 'Widgets' / 'RemoteDesktopPage.vala',
    src / 'Widgets' / 'VirtualCameraNotice.vala',
    config_file,
    dependencies: [
        dependency('glib-2.0'),
        dependency('gio-2.0'),
        dependency('gobject-2.0'),
        dependency('granite-7'),
        dependency('gtk4'),
        dependency('libadwaita-1'),
        dependency('libsecret-1'),
        dependency('switchboard-3'),
    ],
    build_by_default: false,
)

if dbus_daemon.found()
    test('pages', pages_test,
        depends: test_schemas,
        env: {
            'GSETTINGS_SCHEMA_DIR': meson.current_build_dir(),
            'GSETTINGS_BACKEND': 'memory',
            'GIO_USE_NETWORK_MONITOR': 'base',
        },
    )
endif
