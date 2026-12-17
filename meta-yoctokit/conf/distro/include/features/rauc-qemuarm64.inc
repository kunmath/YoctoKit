YOCTOKIT_FEATURES += "rauc-qemuarm64"
YOCTOKIT_FEATURES_LOADED += "rauc-qemuarm64"

require ${@'conf/distro/include/features/rauc.inc' if not bb.utils.contains('YOCTOKIT_FEATURES_LOADED', 'rauc', True, False, d) else ''}

YOCTOKIT_RAUC_COMPATIBLE ?= "yoctokit-qemuarm64"
YOCTOKIT_DATA_LABEL ?= "data"

QB_DEFAULT_BIOS ?= "u-boot.bin"
QB_DRIVE_TYPE ?= "/dev/vd"

WKS_SEARCH_PATH:prepend = "${YOCTOKIT_LAYERDIR}/files/wic:"
YOCTOKIT_RAUC_WKS ?= "yoctokit-rauc-qemuarm64.wks.in"
YOCTOKIT_IMAGE_FSTYPES:append = " wic ext4"
YOCTOKIT_IMAGE_BOOT_FILES:append = " boot.scr uboot.env"

YOCTOKIT_IMAGE_INSTALL += "kernel-image kernel-modules yoctokit-data-mount yoctokit-rauc-uboot-conf libubootenv-bin"
