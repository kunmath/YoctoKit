SUMMARY = "YoctoKit RAUC update bundle for the QEMU reference profiles"
LICENSE = "MIT"

inherit yoctokit-rauc-bundle

python () {
    import yoctokit.sanity

    if not yoctokit.sanity.active_rauc_reference_profiles(d):
        raise bb.parse.SkipRecipe("requires 'rauc-qemux86-64' or 'rauc-qemuarm64' in YOCTOKIT_FEATURES")
}

RAUC_BUNDLE_FORMAT = "verity"
RAUC_BUNDLE_COMPATIBLE ?= "${YOCTOKIT_RAUC_COMPATIBLE}"
RAUC_BUNDLE_SLOTS = "rootfs"
RAUC_SLOT_rootfs = "yoctokit-image-minimal"
RAUC_SLOT_rootfs[fstype] = "ext4"
