YOCTOKIT_FEATURES += "rauc"
YOCTOKIT_FEATURES_LOADED += "rauc"

DISTRO_FEATURES:append = " rauc"

IMAGE_CLASSES:append = " rauc-config-qa"

# "0" when the keyring is installed by a customer rauc-conf.bbappend; it is
# then verified only by do_image_qa.
YOCTOKIT_RAUC_KEYRING_MANAGED ?= "1"
YOCTOKIT_RAUC_KEYRING ??= ""

YOCTOKIT_RAUC_KEYRING:yoctokit-dev ?= "${YOCTOKIT_KEYS_DIR}/dev-keyring.pem"
RAUC_KEY_FILE:yoctokit-dev ?= "${YOCTOKIT_KEYS_DIR}/dev-key.pem"
RAUC_CERT_FILE:yoctokit-dev ?= "${YOCTOKIT_KEYS_DIR}/dev-cert.pem"

YOCTOKIT_IMAGE_INSTALL += "packagegroup-yoctokit-rauc"
