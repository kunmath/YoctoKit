# Common class for YoctoKit images.

# Registered before inheriting core-image so it runs ahead of the image and
# image_types_wic anonymous Python. WKS_FILE is untouched unless a RAUC reference
# profile is on.
python () {
    import yoctokit.sanity

    # Sets WKS_FILE = "${YOCTOKIT_RAUC_WKS}" when YOCTOKIT_RAUC_WKS is defined.
    if yoctokit.sanity.active_rauc_reference_profiles(d):
        yoctokit.sanity.apply_rauc_wks(d)
}

inherit core-image image-buildinfo

CORE_IMAGE_BASE_INSTALL = "packagegroup-core-boot packagegroup-yoctokit-base ${CORE_IMAGE_EXTRA_INSTALL}"

IMAGE_INSTALL:append = " ${YOCTOKIT_IMAGE_INSTALL}"
IMAGE_FEATURES:append = " ${YOCTOKIT_IMAGE_FEATURES}"
IMAGE_FSTYPES:append = " ${YOCTOKIT_IMAGE_FSTYPES}"
IMAGE_EFI_BOOT_FILES:append = " ${YOCTOKIT_IMAGE_EFI_BOOT_FILES}"
IMAGE_BOOT_FILES:append = " ${YOCTOKIT_IMAGE_BOOT_FILES}"
IMAGE_LINK_NAME:append:yoctokit-dev = "-dev"

def yoctokit_ssh_keys_checksum(d):
    path = d.getVar('YOCTOKIT_SSH_AUTHORIZED_KEYS')
    return '%s:%s' % (path, os.path.exists(path)) if path else ''

do_rootfs[file-checksums] += "${@yoctokit_ssh_keys_checksum(d)}"

ROOTFS_POSTPROCESS_COMMAND += "yoctokit_install_ssh_authorized_keys"

python yoctokit_install_ssh_authorized_keys() {
    import yoctokit.sanity

    keys = d.getVar('YOCTOKIT_SSH_AUTHORIZED_KEYS')
    if not keys:
        if d.getVar('YOCTOKIT_DEV') != '1' and \
                bb.utils.contains('IMAGE_FEATURES', 'ssh-server-openssh', True, False, d):
            bb.warn("YoctoKit: ssh-server-openssh is enabled but YOCTOKIT_SSH_AUTHORIZED_KEYS "
                    "is unset; root has no authorized SSH keys in this image.")
        return

    try:
        yoctokit.sanity.install_ssh_authorized_keys(
            d.getVar('IMAGE_ROOTFS'),
            d.getVar('ROOT_HOME') or '/home/root',
            keys,
            set_ownership=True,
        )
    except (OSError, ValueError) as exc:
        bb.error("YoctoKit: cannot install YOCTOKIT_SSH_AUTHORIZED_KEYS: %s" % exc)
        raise bb.BBHandledException()
}
yoctokit_install_ssh_authorized_keys[vardepsexclude] += "YOCTOKIT_SSH_AUTHORIZED_KEYS"

python () {
    import yoctokit.sanity

    errors = yoctokit.sanity.validate_image_prod_safety(d)
    if errors:
        raise bb.parse.SkipRecipe("; ".join(errors))
}

EXTRA_IMAGEDEPENDS:append = "${@bb.utils.contains('YOCTOKIT_FEATURES', 'rauc-qemux86-64', ' ovmf', '', d)}${@bb.utils.contains('YOCTOKIT_FEATURES', 'rauc-qemuarm64', ' u-boot', '', d)}"

def yoctokit_rauc_grub_checksum(d):
    if not bb.utils.contains('YOCTOKIT_FEATURES', 'rauc-qemux86-64', True, False, d):
        return ''
    grub_cfg = d.getVar('YOCTOKIT_RAUC_GRUB_CFG') or bb.utils.which(d.getVar('WKS_SEARCH_PATH') or '', 'yoctokit-rauc-grub.cfg')
    return '%s:True' % grub_cfg if grub_cfg else ''

do_image_wic[depends] += "${@bb.utils.contains('YOCTOKIT_FEATURES', 'rauc-qemux86-64', 'yoctokit-rauc-grub-conf:do_deploy', '', d)}"
do_image_wic[depends] += "${@bb.utils.contains('YOCTOKIT_FEATURES', 'rauc-qemuarm64', 'yoctokit-rauc-uboot-conf:do_deploy', '', d)}"
do_image_wic[file-checksums] += "${@yoctokit_rauc_grub_checksum(d)}"
