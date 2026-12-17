# Container kernel options, applied only when the containers feature and the
# virtualization distro feature are both enabled.
_YOCTOKIT_KERNEL_CONTAINERS := "${@'1' if bb.utils.contains('YOCTOKIT_FEATURES', 'containers', True, False, d) and bb.utils.contains('DISTRO_FEATURES', 'virtualization', True, False, d) else ''}"

FILESEXTRAPATHS:prepend := "${@'${THISDIR}/files:' if d.getVar('_YOCTOKIT_KERNEL_CONTAINERS') else ''}"
SRC_URI:append := "${@' file://yoctokit-containers.cfg' if d.getVar('_YOCTOKIT_KERNEL_CONTAINERS') else ''}"
