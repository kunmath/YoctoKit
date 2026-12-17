SUMMARY = "YoctoKit networking tools"

inherit packagegroup

RDEPENDS:${PN} = " \
    wpa-supplicant \
    iw \
    ethtool \
    curl \
    iproute2 \
    yoctokit-wifi-defaults \
"
