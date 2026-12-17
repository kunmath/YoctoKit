SUMMARY = "Default systemd-networkd DHCP configuration for wireless interfaces"
LICENSE = "MIT"
LIC_FILES_CHKSUM = "file://${COMMON_LICENSE_DIR}/MIT;md5=0835ade698e0bcf8506ecda2f7b4f302"

SRC_URI = "file://80-wlan.network"

S = "${UNPACKDIR}"

inherit allarch

do_install() {
    install -d ${D}${nonarch_libdir}/systemd/network
    install -m 0644 ${S}/80-wlan.network ${D}${nonarch_libdir}/systemd/network/
}

FILES:${PN} = "${nonarch_libdir}/systemd/network/80-wlan.network"
