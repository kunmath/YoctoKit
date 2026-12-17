SUMMARY = "YoctoKit base packagegroup"
DESCRIPTION = "Machine and distro extra runtime dependencies for YoctoKit images."

PACKAGE_ARCH = "${MACHINE_ARCH}"

inherit packagegroup

RDEPENDS:${PN} += "${MACHINE_EXTRA_RDEPENDS} ${DISTRO_EXTRA_RDEPENDS}"
RRECOMMENDS:${PN} += "${MACHINE_EXTRA_RRECOMMENDS} ${DISTRO_EXTRA_RRECOMMENDS}"
