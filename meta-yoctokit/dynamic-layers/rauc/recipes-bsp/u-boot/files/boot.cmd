# RAUC A/B slot selection for the qemuarm64 reference profile.
#
# uboot.env lives on FAT partition 1 and is updated by RAUC (uboot backend):
# BOOT_ORDER lists slots by priority and BOOT_<slot>_LEFT counts the boot
# attempts left. Each boot consumes one attempt until RAUC marks it good.

test -n "${BOOT_ORDER}" || setenv BOOT_ORDER "A B"
test -n "${BOOT_A_LEFT}" || setenv BOOT_A_LEFT 3
test -n "${BOOT_B_LEFT}" || setenv BOOT_B_LEFT 3

setenv BOOT_SLOT
setenv rootpart
for SLOT in ${BOOT_ORDER}; do
    if test -z "${BOOT_SLOT}"; then
        if test "x${SLOT}" = "xA"; then
            if test "${BOOT_A_LEFT}" -gt 0; then
                setexpr BOOT_A_LEFT ${BOOT_A_LEFT} - 1
                setenv BOOT_SLOT A
                setenv rootpart 2
            fi
        elif test "x${SLOT}" = "xB"; then
            if test "${BOOT_B_LEFT}" -gt 0; then
                setexpr BOOT_B_LEFT ${BOOT_B_LEFT} - 1
                setenv BOOT_SLOT B
                setenv rootpart 3
            fi
        fi
    fi
done

if test -z "${BOOT_SLOT}"; then
    # Every slot is out of attempts: reset the counters and fall back to
    # slot A rather than refusing to boot.
    setenv BOOT_ORDER "A B"
    setenv BOOT_A_LEFT 3
    setenv BOOT_B_LEFT 3
    setenv BOOT_SLOT A
    setenv rootpart 2
fi

saveenv

load virtio 0:${rootpart} ${kernel_addr_r} /boot/Image
setenv bootargs "root=/dev/vda${rootpart} rootwait rauc.slot=${BOOT_SLOT} console=ttyAMA0,115200 yoctokit.net=networkd"

if test -n "${fdt_addr}"; then
    setenv yoctokit_fdt_addr ${fdt_addr}
else
    setenv yoctokit_fdt_addr ${fdtcontroladdr}
fi

booti ${kernel_addr_r} - ${yoctokit_fdt_addr}
