YOCTOKIT_FEATURES += "containers"
YOCTOKIT_FEATURES_LOADED += "containers"

# meta-virtualization's layer.conf sets CONTAINER_PROFILE to "default"; keep any
# other upstream choice, otherwise default to podman. The immediate snapshot
# avoids a self-referencing expansion of CONTAINER_PROFILE.
_YOCTOKIT_PREV_CONTAINER_PROFILE := "${CONTAINER_PROFILE}"
YOCTOKIT_CONTAINER_PROFILE ?= "${@d.getVar('_YOCTOKIT_PREV_CONTAINER_PROFILE') if d.getVar('_YOCTOKIT_PREV_CONTAINER_PROFILE') not in (None, '', 'default') else 'podman'}"
CONTAINER_PROFILE = "${YOCTOKIT_CONTAINER_PROFILE}"

DISTRO_FEATURES:append = " virtualization seccomp ipv6"

YOCTOKIT_IMAGE_INSTALL += "packagegroup-yoctokit-containers"
