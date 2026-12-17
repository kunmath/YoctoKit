"""Configuration validation helpers for the YoctoKit distro.

This module must stay importable without BitBake; callers pass any
datastore exposing getVar().
"""

from __future__ import annotations

import os
from pathlib import Path

BUILTIN_FEATURES = frozenset(
    {
        "dev",
        "ssh",
        "networking",
        "ro-rootfs",
        "containers",
        "cve",
        "weston",
        "rauc",
        "rauc-qemux86-64",
        "rauc-qemuarm64",
    }
)

# RAUC reference profile -> the only MACHINE it supports.
RAUC_REFERENCE_PROFILES: dict[str, str] = {
    "rauc-qemux86-64": "qemux86-64",
    "rauc-qemuarm64": "qemuarm64",
}

VALID_DEV_VALUES = ("0", "1")
VALID_CONTAINER_PROFILES = ("podman", "docker")

REQUIRED_COLLECTIONS = {
    "containers": ("virtualization-layer", "kas/features/containers.yml"),
    "rauc": ("rauc", "kas/features/rauc.yml"),
    "rauc-qemux86-64": ("rauc", "kas/features/rauc.yml"),
    "rauc-qemuarm64": ("rauc", "kas/features/rauc.yml"),
}

UNSAFE_PROD_IMAGE_FEATURES = (
    "debug-tweaks",
    "allow-empty-password",
    "empty-root-password",
    "allow-root-login",
)


def _get(d, var: str) -> str:
    value = d.getVar(var)
    return value if value is not None else ""


def _split(d, var: str) -> list[str]:
    return _get(d, var).split()


def active_rauc_reference_profiles(d) -> list[str]:
    """Return enabled RAUC reference profiles in RAUC_REFERENCE_PROFILES order."""
    features = _split(d, "YOCTOKIT_FEATURES")
    return [profile for profile in RAUC_REFERENCE_PROFILES if profile in features]


def validate_config(d) -> tuple[list[str], list[str]]:
    """Validate YoctoKit distro configuration. Returns (errors, warnings)."""
    errors: list[str] = []
    warnings: list[str] = []

    dev = _get(d, "YOCTOKIT_DEV").strip()
    features = _split(d, "YOCTOKIT_FEATURES")
    loaded = set(_split(d, "YOCTOKIT_FEATURES_LOADED"))
    known = set(_split(d, "YOCTOKIT_KNOWN_FEATURES"))
    collections = set(_split(d, "BBFILE_COLLECTIONS"))

    if dev not in VALID_DEV_VALUES:
        errors.append(
            f"YOCTOKIT_DEV must be '0' or '1', got {dev!r}. Enable developer "
            "mode with the --dev option or YOCTOKIT_DEV=1."
        )

    if "dev" in features and dev != "1":
        errors.append(
            "The 'dev' feature must not be listed in YOCTOKIT_FEATURES; developer "
            "mode is enabled only through YOCTOKIT_DEV = \"1\" so committed project "
            "files cannot turn production builds into dev builds."
        )

    if dev == "1" and "dev" not in loaded:
        errors.append(
            "YOCTOKIT_DEV = \"1\" but the 'dev' feature was not loaded (missing "
            "from YOCTOKIT_FEATURES_LOADED). Ensure the distro requires "
            "conf/distro/include/yoctokit-base.inc."
        )

    for feature in features:
        if feature not in known:
            errors.append(
                f"Unknown YoctoKit feature {feature!r} in YOCTOKIT_FEATURES. "
                f"Known features: {' '.join(sorted(known))}. Custom features "
                "must be added to YOCTOKIT_KNOWN_FEATURES."
            )
        elif feature != "dev" and feature in BUILTIN_FEATURES and feature not in loaded:
            errors.append(
                f"YoctoKit feature {feature!r} is listed in YOCTOKIT_FEATURES but "
                "was never loaded. 'YOCTOKIT_FEATURES +=' must be parsed before "
                "'require conf/distro/include/yoctokit-base.inc'; move the "
                "assignment ahead of that require."
            )

    for feature in features:
        required = REQUIRED_COLLECTIONS.get(feature)
        if required is None:
            continue
        collection, fragment = required
        if collection not in collections:
            errors.append(
                f"YoctoKit feature {feature!r} requires the {collection!r} layer "
                f"collection in BBFILE_COLLECTIONS; include {fragment} in the kas "
                "configuration."
            )

    if "containers" in features:
        yk_profile = d.getVar("YOCTOKIT_CONTAINER_PROFILE")
        if yk_profile is not None and yk_profile not in VALID_CONTAINER_PROFILES:
            errors.append(
                "YOCTOKIT_CONTAINER_PROFILE must be one of "
                f"{', '.join(VALID_CONTAINER_PROFILES)}, got {yk_profile!r}."
            )
        profile = _get(d, "CONTAINER_PROFILE")
        if profile not in VALID_CONTAINER_PROFILES:
            errors.append(
                "CONTAINER_PROFILE must be one of "
                f"{', '.join(VALID_CONTAINER_PROFILES)} when the 'containers' "
                f"feature is enabled, got {profile!r}."
            )

    _validate_rauc(d, dev, features, errors, warnings)

    return errors, warnings


def _validate_rauc(
    d, dev: str, features: list[str], errors: list[str], warnings: list[str]
) -> None:
    machine = _get(d, "MACHINE")
    profiles = active_rauc_reference_profiles(d)

    for profile in profiles:
        if "rauc" not in features:
            errors.append(
                f"The {profile!r} feature requires the 'rauc' feature; add "
                "'rauc' to YOCTOKIT_FEATURES."
            )
        required_machine = RAUC_REFERENCE_PROFILES[profile]
        if machine != required_machine:
            errors.append(
                f"The {profile!r} reference profile only supports "
                f"MACHINE = \"{required_machine}\", got {machine!r}."
            )

    if len(profiles) > 1:
        errors.append(
            "YOCTOKIT_FEATURES enables multiple RAUC reference profiles "
            f"({' '.join(profiles)}); enable at most one."
        )

    if "rauc" not in features:
        return

    if not profiles and _get(d, "YOCTOKIT_RAUC_CUSTOM_BOARD") != "1":
        hints = ", ".join(
            f"'{profile}' on {target}" for profile, target in RAUC_REFERENCE_PROFILES.items()
        )
        errors.append(
            f"The 'rauc' feature on MACHINE {machine!r} needs a board-specific "
            "RAUC integration (system.conf, bootloader and partition layout). "
            f"Enable {hints}, or provide your own board "
            "integration and set YOCTOKIT_RAUC_CUSTOM_BOARD = \"1\"."
        )

    if _get(d, "YOCTOKIT_RAUC_KEYRING_MANAGED") == "0":
        return

    keyring = _get(d, "YOCTOKIT_RAUC_KEYRING").strip()
    if keyring and os.path.isfile(keyring):
        return

    problem = (
        f"YOCTOKIT_RAUC_KEYRING {keyring!r} does not exist"
        if keyring
        else "YOCTOKIT_RAUC_KEYRING is not set"
    )
    if dev == "1":
        warnings.append(
            f"{problem}; run ./scripts/gen-dev-keys.sh to create the "
            "development RAUC keys."
        )
    else:
        errors.append(
            f"{problem}. Production RAUC builds need a keyring: set "
            "YOCTOKIT_RAUC_KEYRING to your CA certificate, or set "
            "YOCTOKIT_RAUC_KEYRING_MANAGED = \"0\" if you install the keyring "
            "through your own rauc-conf.bbappend."
        )


def validate_image_prod_safety(d) -> list[str]:
    """Return errors for unsafe IMAGE_FEATURES in production images."""
    if _get(d, "YOCTOKIT_DEV") == "1":
        return []
    if _get(d, "YOCTOKIT_ALLOW_UNSAFE_PROD") == "1":
        return []
    image_features = set(_split(d, "IMAGE_FEATURES"))
    return [
        f"IMAGE_FEATURES contains {feature!r}, which is not allowed in "
        "production images. Build with --dev (YOCTOKIT_DEV=1) or set "
        "YOCTOKIT_ALLOW_UNSAFE_PROD = \"1\" to override."
        for feature in UNSAFE_PROD_IMAGE_FEATURES
        if feature in image_features
    ]


def apply_rauc_wks(d) -> bool:
    """Point WKS_FILE at YOCTOKIT_RAUC_WKS when a RAUC reference profile is enabled.

    WKS_FILE is neither read nor modified otherwise, so lazily expanded
    values keep their original semantics.
    """
    if not active_rauc_reference_profiles(d):
        return False
    if not d.getVar("YOCTOKIT_RAUC_WKS"):
        return False
    d.setVar("WKS_FILE", "${YOCTOKIT_RAUC_WKS}")
    return True


def _inside(root: str, path: str) -> bool:
    return os.path.commonpath([root, path]) == root


def _confined_dir(rootfs_real: str, path: str) -> str:
    """Return path's real location, requiring it to resolve inside rootfs_real."""
    real = os.path.realpath(path)
    if not _inside(rootfs_real, real):
        raise ValueError(f"{path} resolves outside the image rootfs ({real})")
    return real


def install_ssh_authorized_keys(
    rootfs: str, root_home: str, keys_path: str, *, set_ownership: bool = True
) -> Path:
    """Install keys_path as <rootfs><root_home>/.ssh/authorized_keys.

    Every path component is confined to the real rootfs: intermediate
    symlinks are allowed only when they resolve inside it (absolute symlinks
    pointing at host paths are therefore rejected), and .ssh or
    authorized_keys may not be symlinks at all.
    """
    if not os.path.isfile(keys_path):
        raise FileNotFoundError(f"authorized keys file not found: {keys_path}")
    if not rootfs or not os.path.isdir(rootfs):
        raise ValueError(f"invalid image rootfs {rootfs!r}")
    if not root_home or not root_home.startswith("/"):
        raise ValueError(f"ROOT_HOME must be an absolute path, got {root_home!r}")

    rootfs_real = os.path.realpath(rootfs)
    rel_home = os.path.normpath(root_home.lstrip("/"))
    if rel_home in (".", "") or rel_home == ".." or rel_home.startswith("../"):
        raise ValueError(f"ROOT_HOME {root_home!r} escapes or equals the image rootfs")

    current = rootfs_real
    for part in rel_home.split(os.sep):
        candidate = os.path.join(current, part)
        if os.path.islink(candidate) or os.path.exists(candidate):
            current = _confined_dir(rootfs_real, candidate)
            if not os.path.isdir(current):
                raise ValueError(f"{candidate} is not a directory")
        else:
            os.mkdir(candidate, 0o755)
            current = _confined_dir(rootfs_real, candidate)

    ssh_dir = os.path.join(current, ".ssh")
    if os.path.islink(ssh_dir):
        raise ValueError(f"{ssh_dir} must not be a symlink")
    if not os.path.exists(ssh_dir):
        os.mkdir(ssh_dir, 0o700)
    if not os.path.isdir(ssh_dir) or os.path.islink(ssh_dir):
        raise ValueError(f"{ssh_dir} is not a directory")
    _confined_dir(rootfs_real, ssh_dir)
    os.chmod(ssh_dir, 0o700)

    dest = os.path.join(ssh_dir, "authorized_keys")
    if os.path.islink(dest):
        raise ValueError(f"{dest} must not be a symlink")
    with open(keys_path, "rb") as src:
        data = src.read()
    fd = os.open(dest, os.O_WRONLY | os.O_CREAT | os.O_TRUNC | os.O_NOFOLLOW, 0o600)
    try:
        os.fchmod(fd, 0o600)
        view = memoryview(data)
        while view:
            written = os.write(fd, view)
            view = view[written:]
        if set_ownership:
            os.fchown(fd, 0, 0)
    finally:
        os.close(fd)
    if set_ownership:
        os.chown(ssh_dir, 0, 0, follow_symlinks=False)
    return Path(dest)
