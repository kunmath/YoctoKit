# RAUC bundle class with YoctoKit signing checks.
#
# File-based RAUC_KEY_FILE/RAUC_CERT_FILE are checksummed and verified before
# signing; pkcs11: URIs (HSM signing) skip all local file handling.

inherit bundle

DEPENDS += "openssl-native"

BUNDLE_NAME:append:yoctokit-dev = "-dev"
BUNDLE_LINK_NAME:append:yoctokit-dev = "-dev"

python () {
    import yoctokit.rauc_qa

    # Dev images are linked with a "-dev" suffix by yoctokit-image.bbclass.
    if d.getVar('YOCTOKIT_DEV') == '1' and d.getVar('RAUC_SLOT_rootfs') \
            and not d.getVarFlag('RAUC_SLOT_rootfs', 'file'):
        fstype = d.getVarFlag('RAUC_SLOT_rootfs', 'fstype') or 'ext4'
        d.setVarFlag('RAUC_SLOT_rootfs', 'file',
                     '${RAUC_SLOT_rootfs}${IMAGE_MACHINE_SUFFIX}${IMAGE_NAME_SUFFIX}-dev.' + fstype)

    # bundle.bbclass registers the signing files in do_bundle[file-checksums]
    # as ":False" entries; replace them with ":True" entries so key or
    # certificate changes re-sign the bundle. pkcs11: URIs are dropped.
    upstream = {d.getVar(v) or '' for v in ('RAUC_CERT_FILE', 'RAUC_KEY_FILE')}
    flag = d.getVarFlag('do_bundle', 'file-checksums') or ''
    entries = [e for e in flag.split() if e.rsplit(':', 1)[0] not in upstream]
    entries.append(yoctokit.rauc_qa.bundle_signing_file_checksums(
        d.getVar('RAUC_CERT_FILE'), d.getVar('RAUC_KEY_FILE')))
    d.setVarFlag('do_bundle', 'file-checksums', ' '.join(e for e in entries if e))
}

python yoctokit_rauc_check_signing() {
    from pathlib import Path
    import yoctokit.rauc_qa

    is_dev = d.getVar('YOCTOKIT_DEV') == '1'
    hint = " Run ./scripts/gen-dev-keys.sh to create development keys." if is_dev else ""
    for var in ('RAUC_KEY_FILE', 'RAUC_CERT_FILE'):
        value = d.getVar(var) or ''
        if not value:
            bb.fatal("YoctoKit: %s is not set.%s" % (var, hint))
        if value.startswith('pkcs11:'):
            continue
        if not os.path.isfile(value):
            bb.fatal("YoctoKit: %s %s does not exist.%s" % (var, value, hint))

    cert = d.getVar('RAUC_CERT_FILE')
    if cert.startswith('pkcs11:'):
        return
    errors = yoctokit.rauc_qa.validate_cert_not_unofficial_dev(
        Path(cert),
        is_dev=is_dev,
        allow_unsafe=d.getVar('YOCTOKIT_ALLOW_UNSAFE_PROD') == '1',
        openssl_bin=os.path.join(d.getVar('STAGING_BINDIR_NATIVE'), 'openssl'),
    )
    if errors:
        bb.fatal("YoctoKit: RAUC signing certificate rejected:\n  " + "\n  ".join(errors))
}

do_bundle[prefuncs] += "yoctokit_rauc_check_signing"
