i18n.merge_file(
    input: 'sharing.metainfo.xml.in',
    output: meson.project_name() + '.metainfo.xml',
    po_dir: meson.source_root() / 'po' / 'extra',
    type: 'xml',
    install: true,
    install_dir: datadir / 'metainfo'
)

# Oculus Desktop: privileged helper that opens the firewall for DLNA only while sharing is on
firewall_conf = configuration_data()
firewall_conf.set('libexecdir', libexecdir)
configure_file(
    input: 'oculus-sharing-firewall.in',
    output: 'oculus-sharing-firewall',
    configuration: firewall_conf,
    install: true,
    install_dir: libexecdir,
    install_mode: 'rwxr-xr-x'
)
configure_file(
    input: 'io.oculusdesktop.sharing.firewall.policy.in',
    output: 'io.oculusdesktop.sharing.firewall.policy',
    configuration: firewall_conf,
    install: true,
    install_dir: datadir / 'polkit-1' / 'actions'
)
