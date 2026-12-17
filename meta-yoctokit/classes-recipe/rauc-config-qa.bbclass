# Image QA for the installed RAUC system.conf and keyring.

do_image_qa[depends] += "openssl-native:do_populate_sysroot"
IMAGE_QA_COMMANDS += "image_qa_rauc_config"

python image_qa_rauc_config() {
    import os
    from pathlib import Path
    import yoctokit.rauc_qa

    rootfs = d.getVar('IMAGE_ROOTFS')
    has_rauc = os.path.lexists(os.path.join(rootfs, 'usr/bin/rauc'))
    if not has_rauc and 'rauc' not in (d.getVar('PACKAGE_INSTALL') or '').split():
        return

    errors = yoctokit.rauc_qa.validate_rauc_rootfs(
        Path(rootfs),
        is_dev=d.getVar('YOCTOKIT_DEV') == '1',
        allow_unsafe=d.getVar('YOCTOKIT_ALLOW_UNSAFE_PROD') == '1',
        openssl_bin=os.path.join(d.getVar('STAGING_BINDIR_NATIVE'), 'openssl'),
    )
    if errors:
        bb.fatal("YoctoKit RAUC QA failed:\n  " + "\n  ".join(errors))
}
