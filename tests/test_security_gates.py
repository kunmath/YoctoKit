"""Security boundary integration tests (real openssl & real filesystem) and layer invariants."""

from __future__ import annotations

import importlib
import os
import stat
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from types import ModuleType

REPO_ROOT = Path(__file__).resolve().parent.parent
META_YOCTOKIT = REPO_ROOT / "meta-yoctokit"
YOCTOKIT_LIB = META_YOCTOKIT / "lib"


def _load_module(name: str) -> ModuleType:
    lib_str = str(YOCTOKIT_LIB)
    if lib_str not in sys.path:
        sys.path.insert(0, lib_str)
    return importlib.import_module(name)


def _generate_self_signed_cert(dest_cert: Path, cn: str) -> Path:
    dest_key = dest_cert.with_suffix(".key.pem")
    subprocess.run(
        [
            "openssl",
            "req",
            "-x509",
            "-newkey",
            "ec",
            "-pkeyopt",
            "ec_paramgen_curve:prime256v1",
            "-nodes",
            "-keyout",
            str(dest_key),
            "-out",
            str(dest_cert),
            "-days",
            "1",
            "-subj",
            f"/CN={cn}",
        ],
        check=True,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.PIPE,
    )
    return dest_cert


class TestRaucSecurityGates(unittest.TestCase):
    """Real openssl multi-cert and rootfs symlink/traversal QA gates."""

    _tmpdir: tempfile.TemporaryDirectory[str]
    _prod_cert: Path
    _prod_cert_2: Path
    _dev_cert: Path
    _mixed_bundle: Path
    _clean_bundle: Path
    _corrupt_pem: Path

    @classmethod
    def setUpClass(cls) -> None:
        cls._tmpdir = tempfile.TemporaryDirectory()
        base = Path(cls._tmpdir.name)
        cls._prod_cert = _generate_self_signed_cert(base / "prod1.pem", "Acme-Prod")
        cls._prod_cert_2 = _generate_self_signed_cert(base / "prod2.pem", "Acme-Prod-2")
        cls._dev_cert = _generate_self_signed_cert(
            base / "dev.pem", "YoctoKit-UNOFFICIAL-DEV"
        )
        cls._mixed_bundle = base / "mixed-keyring.pem"
        cls._mixed_bundle.write_text(
            cls._prod_cert.read_text(encoding="utf-8")
            + "\n"
            + cls._dev_cert.read_text(encoding="utf-8"),
            encoding="utf-8",
        )
        cls._clean_bundle = base / "clean-keyring.pem"
        cls._clean_bundle.write_text(
            cls._prod_cert.read_text(encoding="utf-8")
            + "\n"
            + cls._prod_cert_2.read_text(encoding="utf-8"),
            encoding="utf-8",
        )
        cls._corrupt_pem = base / "corrupt.pem"
        cls._corrupt_pem.write_text(
            "-----BEGIN CERTIFICATE-----\nNOT_VALID_BASE64\n-----END CERTIFICATE-----\n",
            encoding="utf-8",
        )

    @classmethod
    def tearDownClass(cls) -> None:
        cls._tmpdir.cleanup()

    def setUp(self) -> None:
        self.rauc_qa = _load_module("yoctokit.rauc_qa")

    def _write_system_conf(self, rootfs: Path, rel_conf: str, keyring_path: str) -> None:
        conf = rootfs / rel_conf
        conf.parent.mkdir(parents=True, exist_ok=True)
        conf.write_text(
            "[system]\ncompatible=yoctokit-qemux86-64\nbootloader=grub\n\n"
            f"[keyring]\npath={keyring_path}\n",
            encoding="utf-8",
        )

    def _copy_cert(self, src: Path, dest: Path) -> None:
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_text(src.read_text(encoding="utf-8"), encoding="utf-8")

    def test_multi_cert_bundle_catches_smuggled_dev_cert_in_prod(self) -> None:
        errors = self.rauc_qa.validate_cert_not_unofficial_dev(
            self._mixed_bundle, is_dev=False, allow_unsafe=False
        )
        self.assertTrue(any("YoctoKit-UNOFFICIAL-DEV" in e for e in errors), errors)
        self.assertEqual(
            self.rauc_qa.validate_cert_not_unofficial_dev(self._mixed_bundle, is_dev=True),
            [],
        )
        self.assertEqual(
            self.rauc_qa.validate_cert_not_unofficial_dev(
                self._mixed_bundle, is_dev=False, allow_unsafe=True
            ),
            [],
        )
        self.assertEqual(
            self.rauc_qa.validate_cert_not_unofficial_dev(self._clean_bundle, is_dev=False),
            [],
        )
        self.assertTrue(
            self.rauc_qa.validate_cert_not_unofficial_dev(self._corrupt_pem, is_dev=False)
        )

    def test_rootfs_system_conf_precedence_and_dev_rejection(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            rootfs = Path(tmp)
            self._write_system_conf(rootfs, "usr/lib/rauc/system.conf", "good.pem")
            self._copy_cert(self._prod_cert, rootfs / "usr/lib/rauc/good.pem")
            self.assertEqual(self.rauc_qa.validate_rauc_rootfs(rootfs, is_dev=False), [])

            # /etc/rauc/system.conf takes precedence over /usr/lib/rauc/system.conf
            self._write_system_conf(rootfs, "etc/rauc/system.conf", "mixed.pem")
            self._copy_cert(self._mixed_bundle, rootfs / "etc/rauc/mixed.pem")
            errors = self.rauc_qa.validate_rauc_rootfs(rootfs, is_dev=False)
            self.assertTrue(any("YoctoKit-UNOFFICIAL-DEV" in e for e in errors), errors)

    def test_rootfs_keyring_traversal_and_symlink_escape_rejected(self) -> None:
        with tempfile.TemporaryDirectory() as outer:
            outer_path = Path(outer)
            outside_cert = outer_path / "outside-prod.pem"
            self._copy_cert(self._prod_cert, outside_cert)

            rootfs_trav = outer_path / "rootfs-trav"
            rootfs_trav.mkdir()
            self._write_system_conf(
                rootfs_trav, "etc/rauc/system.conf", "../../../outside-prod.pem"
            )
            self.assertTrue(
                self.rauc_qa.validate_rauc_rootfs(rootfs_trav, is_dev=False),
                "Relative path traversal escaping rootfs must be rejected",
            )

            rootfs_sym = outer_path / "rootfs-sym"
            rootfs_sym.mkdir()
            self._write_system_conf(
                rootfs_sym, "etc/rauc/system.conf", "/etc/rauc/link-keyring.pem"
            )
            (rootfs_sym / "etc/rauc/link-keyring.pem").symlink_to(outside_cert)
            self.assertTrue(
                self.rauc_qa.validate_rauc_rootfs(rootfs_sym, is_dev=False),
                "Symlink keyring escaping rootfs must be rejected",
            )


class TestSshAuthorizedKeysSecurity(unittest.TestCase):
    """Real filesystem symlink/traversal boundary checks for SSH key installation."""

    def setUp(self) -> None:
        self.sanity = _load_module("yoctokit.sanity")
        self._tmp = tempfile.TemporaryDirectory()
        self.rootfs = os.path.join(self._tmp.name, "rootfs")
        self.outside = os.path.join(self._tmp.name, "outside")
        os.makedirs(self.rootfs)
        os.makedirs(self.outside)
        self.key_file = os.path.join(self._tmp.name, "id.pub")
        Path(self.key_file).write_text("ssh-ed25519 AAAA test@host\n", encoding="utf-8")

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def test_path_traversal_and_symlink_escapes_rejected(self) -> None:
        for bad_home in ("/../../etc", "/home/../../outside", "relative/home"):
            with self.subTest(home=bad_home), self.assertRaises(ValueError):
                self.sanity.install_ssh_authorized_keys(self.rootfs, bad_home, self.key_file)

        os.symlink(self.outside, os.path.join(self.rootfs, "home"))
        with self.assertRaises(ValueError):
            self.sanity.install_ssh_authorized_keys(self.rootfs, "/home/root", self.key_file)
        self.assertEqual(os.listdir(self.outside), [])

    def test_authorized_keys_symlink_rejected_and_in_rootfs_install_sets_modes(self) -> None:
        victim = os.path.join(self.outside, "victim")
        Path(victim).write_text("original\n", encoding="utf-8")
        ssh_dir = os.path.join(self.rootfs, "home", "root", ".ssh")
        os.makedirs(ssh_dir)
        os.symlink(victim, os.path.join(ssh_dir, "authorized_keys"))
        with self.assertRaises(ValueError):
            self.sanity.install_ssh_authorized_keys(self.rootfs, "/home/root", self.key_file)
        self.assertEqual(Path(victim).read_text(encoding="utf-8"), "original\n")

        os.unlink(os.path.join(ssh_dir, "authorized_keys"))
        dest = self.sanity.install_ssh_authorized_keys(
            self.rootfs, "/home/root", self.key_file, set_ownership=False
        )
        self.assertEqual(dest.read_text(encoding="utf-8"), "ssh-ed25519 AAAA test@host\n")
        self.assertEqual(stat.S_IMODE(dest.stat().st_mode), 0o600)
        self.assertEqual(stat.S_IMODE(dest.parent.stat().st_mode), 0o700)


class TestLayerIsolationInvariants(unittest.TestCase):
    """Guard core YoctoKit invariants that prevent silent global pollution of builds."""

    def test_zero_bbappend_outside_dynamic_layers(self) -> None:
        dynamic_root = META_YOCTOKIT / "dynamic-layers"
        stray = [
            p.relative_to(META_YOCTOKIT)
            for p in META_YOCTOKIT.rglob("*.bbappend")
            if dynamic_root not in p.parents
        ]
        self.assertEqual(stray, [], f"Found .bbappend outside dynamic-layers/: {stray}")

    def test_no_global_inherit_in_layer_conf(self) -> None:
        layer_conf = (META_YOCTOKIT / "conf" / "layer.conf").read_text(encoding="utf-8")
        for line in layer_conf.splitlines():
            if line.strip() and not line.lstrip().startswith("#"):
                self.assertNotRegex(line, r"^\s*INHERIT\b", f"Global INHERIT in layer.conf: {line!r}")


if __name__ == "__main__":
    unittest.main()
