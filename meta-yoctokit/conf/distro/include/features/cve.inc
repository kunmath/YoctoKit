YOCTOKIT_FEATURES += "cve"
YOCTOKIT_FEATURES_LOADED += "cve"

IMAGE_CLASSES:append = " sbom-cve-check"
SPDX_INCLUDE_VEX ?= "all"
SPDX_INCLUDE_COMPILED_SOURCES:pn-linux-yocto ?= "1"
SPDX_INCLUDE_COMPILED_SOURCES:pn-linux-raspberrypi ?= "1"
SRCREV:pn-sbom-cve-check-update-nvd-native ?= "${AUTOREV}"
SRCREV:pn-sbom-cve-check-update-cvelist-native ?= "${AUTOREV}"
