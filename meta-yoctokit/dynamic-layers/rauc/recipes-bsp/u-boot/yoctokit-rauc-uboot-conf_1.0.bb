SUMMARY = "U-Boot boot configuration for the YoctoKit RAUC qemuarm64 profile"
DESCRIPTION = "Builds the A/B boot.scr and initial uboot.env, mounts the U-Boot \
partition at /boot/uboot and provides fw_env.config for RAUC's uboot backend."
LICENSE = "MIT"
LIC_FILES_CHKSUM = "file://${COMMON_LICENSE_DIR}/MIT;md5=0835ade698e0bcf8506ecda2f7b4f302"

SRC_URI = " \
    file://boot.cmd \
    file://uboot-initial-env.txt \
    file://fw_env.config \
    file://boot-uboot.mount \
    file://10-yoctokit-uboot-env.conf \
    file://merge-uboot-env.sh \
"

S = "${UNPACKDIR}"

DEPENDS += "u-boot-mkimage-native u-boot-mkenvimage-native"

inherit deploy systemd

python () {
    if not bb.utils.contains('YOCTOKIT_FEATURES', 'rauc-qemuarm64', True, False, d):
        raise bb.parse.SkipRecipe("requires 'rauc-qemuarm64' in YOCTOKIT_FEATURES")
}

# uboot.env replaces U-Boot's compiled default environment, so it is seeded
# from the full default environment deployed by u-boot plus the RAUC counters.
do_compile[depends] += "virtual/bootloader:do_deploy"

do_compile() {
    uboot-mkimage -C none -A arm64 -T script -d ${S}/boot.cmd ${B}/boot.scr
    bash ${S}/merge-uboot-env.sh ${DEPLOY_DIR_IMAGE}/u-boot-initial-env ${S}/uboot-initial-env.txt ${B}/uboot-env-merged.txt
    uboot-mkenvimage -s 0x4000 -o ${B}/uboot.env ${B}/uboot-env-merged.txt
}

do_install() {
    install -d -m 0755 ${D}/boot/uboot
    install -d ${D}${sysconfdir}
    install -m 0644 ${S}/fw_env.config ${D}${sysconfdir}/fw_env.config
    install -d ${D}${systemd_system_unitdir}/rauc.service.d
    install -m 0644 ${S}/boot-uboot.mount ${D}${systemd_system_unitdir}/boot-uboot.mount
    install -m 0644 ${S}/10-yoctokit-uboot-env.conf ${D}${systemd_system_unitdir}/rauc.service.d/10-yoctokit-uboot-env.conf
}

do_deploy() {
    install -m 0644 ${B}/boot.scr ${DEPLOYDIR}/boot.scr
    install -m 0644 ${B}/uboot.env ${DEPLOYDIR}/uboot.env
}
addtask deploy after do_compile before do_build

SYSTEMD_SERVICE:${PN} = "boot-uboot.mount"
SYSTEMD_AUTO_ENABLE:${PN} = "enable"

FILES:${PN} += "/boot/uboot ${sysconfdir}/fw_env.config ${systemd_system_unitdir}"
