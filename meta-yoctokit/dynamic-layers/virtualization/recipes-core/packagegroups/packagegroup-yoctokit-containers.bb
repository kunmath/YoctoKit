SUMMARY = "YoctoKit container runtime"

inherit packagegroup features_check

REQUIRED_DISTRO_FEATURES = "virtualization seccomp ipv6"

RDEPENDS:${PN} = " \
    ${@'docker-moby docker-moby-cli' if d.getVar('CONTAINER_PROFILE') == 'docker' else 'podman'} \
"
