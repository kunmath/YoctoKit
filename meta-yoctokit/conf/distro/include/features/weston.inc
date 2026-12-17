YOCTOKIT_FEATURES += "weston"
YOCTOKIT_FEATURES_LOADED += "weston"

# packagegroup-core-weston requires pam when systemd is the init manager.
DISTRO_FEATURES:append = " pam"
YOCTOKIT_IMAGE_FEATURES += "weston"
