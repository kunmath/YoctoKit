YOCTOKIT_FEATURES += "rauc-qemux86-64"
YOCTOKIT_FEATURES_LOADED += "rauc-qemux86-64"

require ${@'conf/distro/include/features/rauc.inc' if not bb.utils.contains('YOCTOKIT_FEATURES_LOADED', 'rauc', True, False, d) else ''}

YOCTOKIT_RAUC_COMPATIBLE ?= "yoctokit-qemux86-64"
YOCTOKIT_DATA_LABEL ?= "data"

EFI_PROVIDER ?= "grub-efi"
QB_DRIVE_TYPE ?= "/dev/vd"
PREFERRED_RPROVIDER_virtual-grub-bootconf ?= "yoctokit-rauc-grub-conf"
MACHINE_FEATURES:append = " efi"

WKS_SEARCH_PATH:prepend = "${YOCTOKIT_LAYERDIR}/files/wic:"
YOCTOKIT_RAUC_GRUB_CFG ?= "${@bb.utils.which(d.getVar('WKS_SEARCH_PATH'), 'yoctokit-rauc-grub.cfg')}"
YOCTOKIT_RAUC_WKS ?= "yoctokit-rauc-qemux86-64.wks.in"
YOCTOKIT_IMAGE_FSTYPES:append = " wic ext4"
YOCTOKIT_IMAGE_EFI_BOOT_FILES:append = " grubenv;EFI/BOOT/grubenv"

YOCTOKIT_IMAGE_INSTALL += "kernel-image kernel-modules yoctokit-data-mount yoctokit-rauc-grub-conf grub-editenv"
