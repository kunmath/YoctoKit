"""RAUC configuration and certificate QA helpers.

This module must stay importable without BitBake so it can be unit tested
directly; callers pass plain paths and flags.
"""

from __future__ import annotations

import configparser
import os
import re
import subprocess
from pathlib import Path

import yoctokit.sanity

UNOFFICIAL_DEV_MARKER = "YoctoKit-UNOFFICIAL-DEV"

# RAUC's own lookup order for its system configuration.
SYSTEM_CONF_LOOKUP = (
    "etc/rauc/system.conf",
    "run/rauc/system.conf",
    "usr/lib/rauc/system.conf",
)

_BEGIN = "-----BEGIN CERTIFICATE-----"
_END = "-----END CERTIFICATE-----"
_CERT_RE = re.compile(re.escape(_BEGIN) + r".*?" + re.escape(_END), re.S)


def extract_pem_certificates(pem_path: Path) -> list[str]:
    """Return every certificate block in pem_path.

    Raises ValueError when the file has no certificates or contains an
    unbalanced BEGIN/END marker.
    """
    text = Path(pem_path).read_text(encoding="utf-8", errors="replace")
    blocks = _CERT_RE.findall(text)
    if not blocks:
        raise ValueError(f"{pem_path}: no PEM certificate found")
    if text.count(_BEGIN) != len(blocks) or text.count(_END) != len(blocks):
        raise ValueError(f"{pem_path}: malformed PEM (unbalanced certificate markers)")
    return [block + "\n" for block in blocks]


def _cert_subject(block: str, openssl_bin: str) -> str:
    proc = subprocess.run(
        [openssl_bin, "x509", "-noout", "-subject"],
        input=block,
        capture_output=True,
        text=True,
        check=False,
    )
    if proc.returncode != 0:
        raise ValueError(proc.stderr.strip() or "openssl x509 failed")
    return proc.stdout.strip()


def validate_cert_not_unofficial_dev(
    cert_path: Path,
    is_dev: bool,
    allow_unsafe: bool = False,
    openssl_bin: str = "openssl",
) -> list[str]:
    """Check every certificate in cert_path; reject dev certs in production."""
    cert_path = Path(cert_path)
    if not cert_path.is_file():
        return [f"certificate file not found: {cert_path}"]
    try:
        blocks = extract_pem_certificates(cert_path)
    except (OSError, ValueError) as exc:
        return [str(exc)]

    errors: list[str] = []
    for index, block in enumerate(blocks, start=1):
        try:
            subject = _cert_subject(block, openssl_bin)
        except (OSError, ValueError) as exc:
            errors.append(f"{cert_path}: certificate #{index} is invalid: {exc}")
            continue
        if UNOFFICIAL_DEV_MARKER in subject and not is_dev and not allow_unsafe:
            errors.append(
                f"{cert_path}: certificate #{index} ({subject}) is a "
                f"{UNOFFICIAL_DEV_MARKER} certificate, which is not allowed in "
                "production builds. Use your own production certificates or set "
                "YOCTOKIT_ALLOW_UNSAFE_PROD = \"1\" to override."
            )
    return errors


def _inside(root: str, path: str) -> bool:
    return os.path.commonpath([root, path]) == root


def _parse_keyring_path(conf: Path) -> str | None:
    parser = configparser.ConfigParser(interpolation=None, strict=False)
    parser.read_string(conf.read_text(encoding="utf-8"))
    if not parser.has_option("keyring", "path"):
        return None
    return parser.get("keyring", "path").strip() or None


def validate_rauc_rootfs(
    rootfs_dir: Path,
    is_dev: bool,
    allow_unsafe: bool = False,
    openssl_bin: str = "openssl",
) -> list[str]:
    """Validate the RAUC system.conf and keyring installed in rootfs_dir."""
    rootfs_real = Path(os.path.realpath(rootfs_dir))
    root = str(rootfs_real)

    conf: Path | None = None
    for rel in SYSTEM_CONF_LOOKUP:
        candidate = rootfs_real / rel
        if candidate.exists() or candidate.is_symlink():
            conf = candidate
            break
    if conf is None:
        return [
            f"no RAUC system.conf found in {rootfs_dir} "
            f"(searched /{', /'.join(SYSTEM_CONF_LOOKUP)})"
        ]

    conf_real = os.path.realpath(conf)
    if not _inside(root, conf_real):
        return [f"{conf} resolves outside the image rootfs ({conf_real})"]
    if not os.path.isfile(conf_real):
        return [f"{conf} is not a regular file"]

    try:
        keyring = _parse_keyring_path(Path(conf_real))
    except (OSError, configparser.Error) as exc:
        return [f"cannot parse {conf}: {exc}"]
    if keyring is None:
        return [f"{conf} has no [keyring] path= entry"]

    if keyring.startswith("/"):
        keyring_path = os.path.join(root, keyring.lstrip("/"))
    else:
        keyring_path = os.path.join(os.path.dirname(conf_real), keyring)
    keyring_real = os.path.realpath(keyring_path)
    if not _inside(root, keyring_real):
        return [
            f"RAUC keyring {keyring!r} from {conf} resolves outside the image "
            f"rootfs ({keyring_real})"
        ]
    if not os.path.isfile(keyring_real):
        return [f"RAUC keyring {keyring!r} from {conf} not found in the image rootfs"]

    return validate_cert_not_unofficial_dev(
        Path(keyring_real), is_dev, allow_unsafe, openssl_bin
    )


def _features(d) -> list[str]:
    return (d.getVar("YOCTOKIT_FEATURES") or "").split()


def _managed_keyring(d) -> str:
    """Return YOCTOKIT_RAUC_KEYRING when rauc is on and YoctoKit manages it."""
    if "rauc" not in _features(d):
        return ""
    if (d.getVar("YOCTOKIT_RAUC_KEYRING_MANAGED") or "") == "0":
        return ""
    return (d.getVar("YOCTOKIT_RAUC_KEYRING") or "").strip()


def rauc_conf_extrapaths(d) -> str:
    """FILESEXTRAPATHS prefix for rauc-conf: keyring dir, then profile files."""
    paths = []
    keyring = _managed_keyring(d)
    if keyring:
        paths.append(os.path.dirname(keyring))
    if yoctokit.sanity.active_rauc_reference_profiles(d):
        paths.append(os.path.join(d.getVar("THISDIR"), "files"))
    return "".join(p + ":" for p in paths)


def rauc_conf_keyring_file(d) -> str | None:
    """RAUC_KEYRING_FILE override for rauc-conf, or None to leave it alone."""
    keyring = _managed_keyring(d)
    return os.path.basename(keyring) if keyring else None


def bundle_signing_file_checksums(cert_file: str | None, key_file: str | None) -> str:
    """do_bundle file-checksums entries for file-based signing material."""
    return " ".join(
        f"{path}:True"
        for path in (cert_file, key_file)
        if path and not path.startswith("pkcs11:")
    )
