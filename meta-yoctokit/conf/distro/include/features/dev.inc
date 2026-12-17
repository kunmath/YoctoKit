# Development conveniences. Enabled at command time via YOCTOKIT_DEV = "1".

YOCTOKIT_FEATURES += "dev"
YOCTOKIT_FEATURES_LOADED += "dev"

YOCTOKIT_IMAGE_FEATURES += "allow-root-login empty-root-password allow-empty-password"
# Package management is useless on a read-only rootfs.
YOCTOKIT_IMAGE_FEATURES += "${@'' if bb.utils.contains('YOCTOKIT_FEATURES', 'ro-rootfs', True, False, d) else 'package-management'}"
YOCTOKIT_IMAGE_INSTALL += "packagegroup-yoctokit-dev"
