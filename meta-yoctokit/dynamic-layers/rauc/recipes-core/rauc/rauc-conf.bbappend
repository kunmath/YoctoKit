# Keyring: dirname(YOCTOKIT_RAUC_KEYRING) joins FILESEXTRAPATHS and
# RAUC_KEYRING_FILE = basename(...), so it unpacks as ${UNPACKDIR}/${RAUC_KEYRING_FILE},
# unless YOCTOKIT_RAUC_KEYRING_MANAGED = "0". With a RAUC reference profile
# (rauc-qemux86-64 or rauc-qemuarm64), the per-MACHINE system.conf.in is
# rendered over the upstream system.conf.
# Both gated on YOCTOKIT_FEATURES at parse time.
FILESEXTRAPATHS:prepend := "${@yoctokit.rauc_qa.rauc_conf_extrapaths(d)}"

_YOCTOKIT_RAUC_QEMU := "${@'1' if yoctokit.sanity.active_rauc_reference_profiles(d) else ''}"
SRC_URI:append := "${@' file://system.conf.in' if d.getVar('_YOCTOKIT_RAUC_QEMU') else ''}"

python () {
    import yoctokit.rauc_qa

    keyring_file = yoctokit.rauc_qa.rauc_conf_keyring_file(d)
    if keyring_file:
        d.setVar('RAUC_KEYRING_FILE', keyring_file)
    if d.getVar('_YOCTOKIT_RAUC_QEMU'):
        d.appendVarFlag('do_install', 'prefuncs', ' yoctokit_render_rauc_system_conf')
        d.appendVarFlag('do_install', 'vardeps', ' YOCTOKIT_RAUC_COMPATIBLE RAUC_KEYRING_FILE YOCTOKIT_DATA_MOUNT')
}

# Renders system.conf.in over the unpacked system.conf that do_install copies
# into ${nonarch_libdir}/rauc; replaces @RAUC_COMPATIBLE@, @RAUC_KEYRING_FILE@
# and @DATA_MOUNT@ (YOCTOKIT_DATA_MOUNT, default /data).
yoctokit_render_rauc_system_conf[vardeps] += "YOCTOKIT_DATA_MOUNT"
python yoctokit_render_rauc_system_conf() {
    unpackdir = d.getVar('UNPACKDIR')
    with open(os.path.join(unpackdir, 'system.conf.in'), encoding='utf-8') as f:
        text = f.read()
    text = text.replace('@RAUC_COMPATIBLE@', d.getVar('YOCTOKIT_RAUC_COMPATIBLE'))
    text = text.replace('@RAUC_KEYRING_FILE@', d.getVar('RAUC_KEYRING_FILE'))
    text = text.replace('@DATA_MOUNT@', d.getVar('YOCTOKIT_DATA_MOUNT') or '/data')
    with open(os.path.join(unpackdir, 'system.conf'), 'w', encoding='utf-8') as f:
        f.write(text)
}
