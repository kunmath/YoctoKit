"""Offline KAS integration tests: repo pins, layer closures, and composition matrix."""

from __future__ import annotations

import re
import unittest
from pathlib import Path

import yaml

from tests.kas_test_utils import enabled_layers, kas_dump_offline

REPO_ROOT = Path(__file__).resolve().parent.parent
HEX_SHA40_RE = re.compile(r"^[0-9a-f]{40}$")

# Transitive layer closures expected when resolving each kas/layers/<name>.yml
EXPECTED_LAYER_CLOSURES: dict[str, dict[str, set[str]]] = {
    "meta-oe": {"meta-openembedded": {"meta-oe"}},
    "meta-python": {"meta-openembedded": {"meta-oe", "meta-python"}},
    "meta-networking": {"meta-openembedded": {"meta-oe", "meta-python", "meta-networking"}},
    "meta-filesystems": {
        "meta-openembedded": {"meta-oe", "meta-python", "meta-networking", "meta-filesystems"}
    },
    "meta-virtualization": {
        "meta-openembedded": {"meta-oe", "meta-python", "meta-networking", "meta-filesystems"},
        "meta-virtualization": {"."},
    },
    "meta-rauc": {"meta-rauc": {"."}},
    "meta-raspberrypi": {"meta-raspberrypi": {"."}},
    "meta-yocto-bsp": {"meta-yocto": {"meta-yocto-bsp"}},
}

EXPECTED_MACHINES: dict[str, dict[str, set[str]]] = {
    "qemuarm64": {"openembedded-core": {"meta"}, "yoctokit": {"meta-yoctokit"}},
    "qemux86-64": {"openembedded-core": {"meta"}, "yoctokit": {"meta-yoctokit"}},
    "genericx86-64": {
        "openembedded-core": {"meta"},
        "yoctokit": {"meta-yoctokit"},
        "meta-yocto": {"meta-yocto-bsp"},
    },
    "raspberrypi4-64": {
        "openembedded-core": {"meta"},
        "yoctokit": {"meta-yoctokit"},
        "meta-raspberrypi": {"."},
    },
    "raspberrypi5": {
        "openembedded-core": {"meta"},
        "yoctokit": {"meta-yoctokit"},
        "meta-raspberrypi": {"."},
    },
}

EXPECTED_FEATURES: dict[str, dict[str, set[str]]] = {
    "ssh": {},
    "networking": {},
    "ro-rootfs": {},
    "cve": {},
    "weston": {},
    "containers": {
        "meta-openembedded": {"meta-oe", "meta-python", "meta-networking", "meta-filesystems"},
        "meta-virtualization": {"."},
    },
    "rauc": {"meta-rauc": {"."}},
    "rauc-qemux86-64": {"meta-rauc": {"."}},
    "rauc-qemuarm64": {"meta-rauc": {"."}},
}


class TestKasIntegration(unittest.TestCase):
    """Verify KAS 5.5 schema, repo pins, layer closures, and machine x feature matrix."""

    def test_repo_pins_format_and_empty_layers(self) -> None:
        repo_files = sorted((REPO_ROOT / "kas" / "repos").glob("*.yml"))
        self.assertTrue(repo_files, "Expected kas/repos/*.yml files")

        for path in repo_files:
            repo_name = path.stem
            rel = str(path.relative_to(REPO_ROOT))
            with self.subTest(repo=repo_name):
                raw = yaml.safe_load(path.read_text(encoding="utf-8"))
                self.assertEqual(raw["header"]["version"], 23)
                spec = raw["repos"][repo_name]
                self.assertRegex(str(spec.get("commit", "")), HEX_SHA40_RE)
                self.assertEqual(spec.get("path"), f"sources/{repo_name}")
                self.assertIn("layers", spec)
                self.assertEqual(spec["layers"], {})

                dumped = kas_dump_offline([rel], REPO_ROOT)
                self.assertEqual(enabled_layers(dumped, repo_name), set())

    def test_layer_transitive_closures(self) -> None:
        for layer_name, expected_closure in EXPECTED_LAYER_CLOSURES.items():
            rel = f"kas/layers/{layer_name}.yml"
            with self.subTest(layer=layer_name):
                dumped = kas_dump_offline([rel], REPO_ROOT)
                for repo_name, expected in expected_closure.items():
                    self.assertEqual(enabled_layers(dumped, repo_name), expected)

    def test_base_and_machines_composition(self) -> None:
        base_dumped = kas_dump_offline(["kas/base.yml"], REPO_ROOT)
        self.assertEqual(base_dumped["distro"], "yoctokit")
        self.assertEqual(base_dumped["env"]["YOCTOKIT_DEV"], "0")
        self.assertNotIn("rm_work", base_dumped["local_conf_header"]["10-yoctokit-base"])

        for machine_name, expected_repos in EXPECTED_MACHINES.items():
            with self.subTest(machine=machine_name):
                dumped = kas_dump_offline(
                    ["kas/base.yml", f"kas/machines/{machine_name}.yml"], REPO_ROOT
                )
                self.assertEqual(dumped["machine"], machine_name)
                self.assertEqual(dumped["env"]["YOCTOKIT_DEV"], "0")
                for repo_name, expected in expected_repos.items():
                    self.assertEqual(enabled_layers(dumped, repo_name), expected)

    def test_no_dev_feature_file_exists(self) -> None:
        self.assertFalse(
            (REPO_ROOT / "kas" / "features" / "dev.yml").exists(),
            "Dev mode is command-time only; kas/features/dev.yml must not exist",
        )

    def test_features_standalone_and_layer_closures(self) -> None:
        for feat_name, expected_extra_layers in EXPECTED_FEATURES.items():
            rel = f"kas/features/{feat_name}.yml"
            with self.subTest(feature=feat_name):
                dumped = kas_dump_offline([rel], REPO_ROOT)
                for repo_name, expected in expected_extra_layers.items():
                    self.assertEqual(enabled_layers(dumped, repo_name), expected)
                headers = dumped.get("local_conf_header") or {}
                self.assertIn(f"30-yoctokit-feature-{feat_name}", headers)

    def test_full_machine_feature_composition_matrix(self) -> None:
        common_features = [
            "kas/features/ssh.yml",
            "kas/features/networking.yml",
            "kas/features/ro-rootfs.yml",
            "kas/features/containers.yml",
            "kas/features/cve.yml",
            "kas/features/weston.yml",
        ]
        for machine_name, expected_machine_layers in EXPECTED_MACHINES.items():
            feature_files = list(common_features)
            if machine_name == "qemux86-64":
                feature_files.append("kas/features/rauc-qemux86-64.yml")
            elif machine_name == "qemuarm64":
                feature_files.append("kas/features/rauc-qemuarm64.yml")
            else:
                feature_files.append("kas/features/rauc.yml")

            files = ["kas/base.yml", f"kas/machines/{machine_name}.yml", *feature_files]
            with self.subTest(machine=machine_name):
                dumped = kas_dump_offline(files, REPO_ROOT)
                self.assertEqual(dumped["machine"], machine_name)
                self.assertEqual(dumped["env"]["YOCTOKIT_DEV"], "0")

                expected_all: dict[str, set[str]] = {
                    k: set(v) for k, v in expected_machine_layers.items()
                }
                expected_all.setdefault("meta-openembedded", set()).update(
                    {"meta-oe", "meta-python", "meta-networking", "meta-filesystems"}
                )
                expected_all.setdefault("meta-virtualization", set()).add(".")
                expected_all.setdefault("meta-rauc", set()).add(".")
                for repo_name, expected in expected_all.items():
                    self.assertEqual(enabled_layers(dumped, repo_name), expected)

                header_keys = sorted((dumped.get("local_conf_header") or {}).keys())
                self.assertEqual(header_keys[0], "10-yoctokit-base")
                self.assertTrue(
                    any(k.startswith("30-yoctokit-feature-") for k in header_keys),
                    f"Missing 30-yoctokit-feature-* headers for {machine_name}: {header_keys}",
                )


if __name__ == "__main__":
    unittest.main()
