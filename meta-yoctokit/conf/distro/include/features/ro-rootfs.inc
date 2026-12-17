YOCTOKIT_FEATURES += "ro-rootfs"
YOCTOKIT_FEATURES_LOADED += "ro-rootfs"

# Persistent writable partition, mounted by label.
YOCTOKIT_DATA_MOUNT ?= "/data"
YOCTOKIT_DATA_LABEL ?= "data"

YOCTOKIT_IMAGE_FEATURES += "read-only-rootfs"
YOCTOKIT_IMAGE_INSTALL += "yoctokit-data-mount"
