SUMMARY = "Hello world service for the starter product"
LICENSE = "MIT"
LIC_FILES_CHKSUM = "file://${COMMON_LICENSE_DIR}/MIT;md5=0835ade698e0bcf8506ecda2f7b4f302"

SRC_URI = "file://hello-starter.sh \
           file://hello-starter.service"

S = "${UNPACKDIR}"

inherit systemd

SYSTEMD_SERVICE:${PN} = "hello-starter.service"

do_install() {
    install -d ${D}${bindir} ${D}${systemd_system_unitdir}
    install -m 0755 ${S}/hello-starter.sh ${D}${bindir}/hello-starter
    install -m 0644 ${S}/hello-starter.service ${D}${systemd_system_unitdir}/hello-starter.service
}

FILES:${PN} += "${systemd_system_unitdir}/hello-starter.service"
