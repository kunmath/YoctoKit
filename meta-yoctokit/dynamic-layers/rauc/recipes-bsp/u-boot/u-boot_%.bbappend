# With rauc-qemuarm64, U-Boot keeps its environment in uboot.env on FAT
# partition 1 of the virtio disk instead of QEMU pflash. Gated on
# YOCTOKIT_FEATURES at parse time so u-boot is untouched otherwise.
_YOCTOKIT_RAUC_QEMUARM64 := "${@'1' if 'rauc-qemuarm64' in (d.getVar('YOCTOKIT_FEATURES') or '').split() else ''}"
FILESEXTRAPATHS:prepend := "${@'${THISDIR}/files:' if d.getVar('_YOCTOKIT_RAUC_QEMUARM64') else ''}"
SRC_URI:append := "${@' file://yoctokit-rauc-qemuarm64.cfg' if d.getVar('_YOCTOKIT_RAUC_QEMUARM64') else ''}"
