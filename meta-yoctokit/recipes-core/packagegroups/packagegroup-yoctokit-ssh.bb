SUMMARY = "YoctoKit SSH extras"

inherit packagegroup

RDEPENDS:${PN} = " \
    openssh-sftp-server \
"
