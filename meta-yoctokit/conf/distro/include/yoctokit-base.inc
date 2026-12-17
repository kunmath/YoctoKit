# Shared YoctoKit distro policy. Add features with "YOCTOKIT_FEATURES += ..."
# before this file is required, otherwise the dispatcher below cannot see them.

YOCTOKIT_BASE_INCLUDED = "1"

YOCTOKIT_REPO_ROOT ?= "${@os.path.normpath(os.path.join(d.getVar('COREBASE'), '..', '..'))}"
YOCTOKIT_KEYS_DIR ?= "${YOCTOKIT_REPO_ROOT}/keys"

YOCTOKIT_KNOWN_FEATURES ?= "dev ssh networking ro-rootfs containers cve weston rauc rauc-qemux86-64 rauc-qemuarm64"
YOCTOKIT_FEATURES ??= ""
YOCTOKIT_FEATURES_LOADED ??= ""

YOCTOKIT_IMAGE_FEATURES ??= ""
YOCTOKIT_IMAGE_INSTALL ??= ""
YOCTOKIT_IMAGE_FSTYPES ??= ""
YOCTOKIT_IMAGE_EFI_BOOT_FILES ??= ""
YOCTOKIT_IMAGE_BOOT_FILES ??= ""
YOCTOKIT_IMAGE_FSTYPES:append:qemuall = " ext4"

YOCTOKIT_ALLOW_UNSAFE_PROD ??= "0"
YOCTOKIT_SSH_AUTHORIZED_KEYS ??= ""
YOCTOKIT_DEV ??= "0"

# Non-empty, non "ip=" kernel argument: QEMU SLIRP boots then rely on
# systemd-networkd DHCP instead of kernel-level IP configuration.
QB_CMDLINE_IP_SLIRP ?= "yoctokit.net=networkd"

INHERIT += "yoctokit-sanity"

DISTROOVERRIDES:append = "${@':yoctokit-dev' if d.getVar('YOCTOKIT_DEV') == '1' else ''}"

require ${@'conf/distro/include/features/dev.inc' if d.getVar('YOCTOKIT_DEV') == '1' and not bb.utils.contains('YOCTOKIT_FEATURES_LOADED', 'dev', True, False, d) else ''}

# Fixed dispatch order; rauc must precede its reference profiles.
require ${@'conf/distro/include/features/ssh.inc' if bb.utils.contains('YOCTOKIT_FEATURES', 'ssh', True, False, d) and not bb.utils.contains('YOCTOKIT_FEATURES_LOADED', 'ssh', True, False, d) else ''}
require ${@'conf/distro/include/features/networking.inc' if bb.utils.contains('YOCTOKIT_FEATURES', 'networking', True, False, d) and not bb.utils.contains('YOCTOKIT_FEATURES_LOADED', 'networking', True, False, d) else ''}
require ${@'conf/distro/include/features/ro-rootfs.inc' if bb.utils.contains('YOCTOKIT_FEATURES', 'ro-rootfs', True, False, d) and not bb.utils.contains('YOCTOKIT_FEATURES_LOADED', 'ro-rootfs', True, False, d) else ''}
require ${@'conf/distro/include/features/containers.inc' if bb.utils.contains('YOCTOKIT_FEATURES', 'containers', True, False, d) and not bb.utils.contains('YOCTOKIT_FEATURES_LOADED', 'containers', True, False, d) else ''}
require ${@'conf/distro/include/features/cve.inc' if bb.utils.contains('YOCTOKIT_FEATURES', 'cve', True, False, d) and not bb.utils.contains('YOCTOKIT_FEATURES_LOADED', 'cve', True, False, d) else ''}
require ${@'conf/distro/include/features/weston.inc' if bb.utils.contains('YOCTOKIT_FEATURES', 'weston', True, False, d) and not bb.utils.contains('YOCTOKIT_FEATURES_LOADED', 'weston', True, False, d) else ''}
require ${@'conf/distro/include/features/rauc.inc' if bb.utils.contains('YOCTOKIT_FEATURES', 'rauc', True, False, d) and not bb.utils.contains('YOCTOKIT_FEATURES_LOADED', 'rauc', True, False, d) else ''}
require ${@'conf/distro/include/features/rauc-qemux86-64.inc' if bb.utils.contains('YOCTOKIT_FEATURES', 'rauc-qemux86-64', True, False, d) and not bb.utils.contains('YOCTOKIT_FEATURES_LOADED', 'rauc-qemux86-64', True, False, d) else ''}
require ${@'conf/distro/include/features/rauc-qemuarm64.inc' if bb.utils.contains('YOCTOKIT_FEATURES', 'rauc-qemuarm64', True, False, d) and not bb.utils.contains('YOCTOKIT_FEATURES_LOADED', 'rauc-qemuarm64', True, False, d) else ''}
