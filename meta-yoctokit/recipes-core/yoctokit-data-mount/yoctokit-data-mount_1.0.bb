SUMMARY = "Native systemd mount for the YoctoKit persistent data partition"
DESCRIPTION = "Mounts the labelled data partition, prepares persistent \
directories and bind-mounts SSH host keys onto /run/ssh."
LICENSE = "MIT"
LIC_FILES_CHKSUM = "file://${COMMON_LICENSE_DIR}/MIT;md5=0835ade698e0bcf8506ecda2f7b4f302"

SRC_URI = " \
    file://data.mount.in \
    file://10-yoctokit-timeout.conf \
    file://yoctokit-data-init.sh \
    file://yoctokit-data-init.service.in \
    file://10-sshdgenkeys-data.conf \
    file://10-rauc-data.conf.in \
"

S = "${UNPACKDIR}"

YOCTOKIT_DATA_MOUNT ?= "/data"
YOCTOKIT_DATA_LABEL ?= "data"

YOCTOKIT_DATA_MOUNT_UNIT = "${@yoctokit.systemd_utils.mount_unit_name(d.getVar('YOCTOKIT_DATA_MOUNT'))}"
YOCTOKIT_DATA_RAUC = "${@'1' if bb.utils.contains('DISTRO_FEATURES', 'rauc', True, False, d) or bb.utils.contains('YOCTOKIT_FEATURES', 'rauc', True, False, d) else '0'}"

inherit systemd features_check

REQUIRED_DISTRO_FEATURES = "systemd"

# Rendered in Python: unit names contain literal \xNN escapes that sed would mangle.
python do_install() {
    import os
    import yoctokit.systemd_utils as su

    dest = d.getVar('D')
    unpackdir = d.getVar('UNPACKDIR')
    data_mount = d.getVar('YOCTOKIT_DATA_MOUNT')
    libexecdir = d.getVar('libexecdir')
    unitdir = dest + d.getVar('systemd_system_unitdir')

    def makedir(path):
        os.makedirs(path, exist_ok=True)
        os.chmod(path, 0o755)

    def write(path, content, mode):
        makedir(os.path.dirname(path))
        with open(path, 'w', encoding='utf-8') as f:
            f.write(content)
        os.chmod(path, mode)

    def read(name):
        with open(os.path.join(unpackdir, name), encoding='utf-8') as f:
            return f.read()

    makedir(dest + data_mount)

    write(dest + libexecdir + '/yoctokit-data-init', read('yoctokit-data-init.sh'), 0o755)

    templates = {name: read(name) for name in (
        'data.mount.in',
        'yoctokit-data-init.service.in',
        '10-sshdgenkeys-data.conf',
        '10-rauc-data.conf.in',
        '10-yoctokit-timeout.conf',
    )}
    units = su.render_data_mount_units(
        templates,
        data_mount,
        d.getVar('YOCTOKIT_DATA_LABEL'),
        libexecdir,
        d.getVar('YOCTOKIT_DATA_RAUC') == '1',
    )
    for relpath, content in units.items():
        write(os.path.join(unitdir, relpath), content, 0o644)
}

SYSTEMD_SERVICE:${PN} = "${YOCTOKIT_DATA_MOUNT_UNIT} yoctokit-data-init.service"
SYSTEMD_AUTO_ENABLE:${PN} = "enable"

FILES:${PN} += "${YOCTOKIT_DATA_MOUNT} ${libexecdir}/yoctokit-data-init ${systemd_system_unitdir}"

RDEPENDS:${PN} += "util-linux-mountpoint util-linux-mount"
