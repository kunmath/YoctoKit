SUMMARY = "GRUB boot configuration for the YoctoKit RAUC qemux86-64 profile"
DESCRIPTION = "Provides virtual-grub-bootconf, mounts the EFI partition at \
/boot/efi for RAUC's grubenv access and deploys the initial A/B grubenv."
LICENSE = "MIT"
LIC_FILES_CHKSUM = "file://${COMMON_LICENSE_DIR}/MIT;md5=0835ade698e0bcf8506ecda2f7b4f302"

SRC_URI = " \
    file://boot-efi.mount \
    file://10-yoctokit-grubenv.conf \
"

S = "${UNPACKDIR}"

PROVIDES += "virtual-grub-bootconf"
RPROVIDES:${PN} += "virtual-grub-bootconf"

DEPENDS += "grub-native"

inherit deploy systemd

python () {
    if not bb.utils.contains('YOCTOKIT_FEATURES', 'rauc-qemux86-64', True, False, d):
        raise bb.parse.SkipRecipe("requires 'rauc-qemux86-64' in YOCTOKIT_FEATURES")
}

do_compile() {
    rm -f ${B}/grubenv
    grub-editenv ${B}/grubenv create
    grub-editenv ${B}/grubenv set ORDER="A B" A_OK=1 B_OK=0 A_TRY=0 B_TRY=0
}

do_install() {
    install -d -m 0755 ${D}/boot/efi
    install -d ${D}${systemd_system_unitdir}/rauc.service.d
    install -m 0644 ${S}/boot-efi.mount ${D}${systemd_system_unitdir}/boot-efi.mount
    install -m 0644 ${S}/10-yoctokit-grubenv.conf ${D}${systemd_system_unitdir}/rauc.service.d/10-yoctokit-grubenv.conf
}

do_deploy() {
    install -m 0644 ${B}/grubenv ${DEPLOYDIR}/grubenv
}
addtask deploy after do_compile before do_build

SYSTEMD_SERVICE:${PN} = "boot-efi.mount"
SYSTEMD_AUTO_ENABLE:${PN} = "enable"

FILES:${PN} += "/boot/efi ${systemd_system_unitdir}"
