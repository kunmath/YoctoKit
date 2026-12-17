SUMMARY = "YoctoKit development tools"

inherit packagegroup

RDEPENDS:${PN} = " \
    gdbserver \
    strace \
    less \
    procps \
"
