"""Integration checks verifying catalog.yaml matches actual kas/ files and kas dump output."""

from __future__ import annotations

import datetime
import re
import unittest
from pathlib import Path
from typing import Any

import yaml

from tests.kas_test_utils import enabled_layers, kas_dump_offline

REPO_ROOT = Path(__file__).resolve().parent.parent
CATALOG_PATH = REPO_ROOT / "catalog.yaml"
KAS_MACHINES_DIR = REPO_ROOT / "kas" / "machines"
KAS_LAYERS_DIR = REPO_ROOT / "kas" / "layers"
KAS_FEATURES_DIR = REPO_ROOT / "kas" / "features"

HEX_SHA40_RE = re.compile(r"^[0-9a-f]{40}$")
YOCTOKIT_FEATURE_TOKEN_RE = re.compile(r'YOCTOKIT_FEATURES\s*\+=\s*"([^"]+)"')
VALID_SUPPORT_TIERS = frozenset({"verified", "reference", "experimental"})

COLLECTION_TO_LAYER_NAME: dict[str, str] = {
    "openembedded-layer": "meta-oe",
    "meta-python": "meta-python",
    "networking-layer": "meta-networking",
    "filesystems-layer": "meta-filesystems",
    "virtualization-layer": "meta-virtualization",
    "rauc": "meta-rauc",
    "raspberrypi": "meta-raspberrypi",
    "yoctobsp": "meta-yocto-bsp",
}
CORE_LAYER_ALIASES = frozenset({"core", "openembedded-core", "meta"})


def _entries_by_name(section: Any, section_name: str) -> dict[str, dict[str, Any]]:
    if isinstance(section, dict):
        return {str(k): v for k, v in section.items() if isinstance(v, dict)}
    if isinstance(section, list):
        return {str(item["name"]): item for item in section if isinstance(item, dict) and item.get("name")}
    raise AssertionError(f"catalog.yaml {section_name} must be a mapping or list")


def _resolved_layer_names(dumped: dict[str, Any]) -> set[str]:
    resolved: set[str] = set()
    for repo_name in dumped.get("repos") or {}:
        for layer_key in enabled_layers(dumped, repo_name):
            resolved.add(repo_name if layer_key == "." else layer_key)
    return resolved


def _normalize_layer_dep(dep: str) -> str:
    cleaned = dep.strip()
    if cleaned.startswith("kas/layers/") and cleaned.endswith(".yml"):
        cleaned = Path(cleaned).stem
    return COLLECTION_TO_LAYER_NAME.get(cleaned, cleaned)


class TestCatalogTruthfulness(unittest.TestCase):
    """Verify catalog.yaml stays 1:1 truthful with kas/ files, kas dump, and meta-yoctokit/."""

    @classmethod
    def setUpClass(cls) -> None:
        cls.catalog = yaml.safe_load(CATALOG_PATH.read_text(encoding="utf-8"))
        assert isinstance(cls.catalog, dict), "catalog.yaml must be a YAML mapping"

    def test_inventory_matches_kas_files_one_to_one(self) -> None:
        for section, kas_dir in (
            ("machines", KAS_MACHINES_DIR),
            ("layers", KAS_LAYERS_DIR),
            ("features", KAS_FEATURES_DIR),
        ):
            with self.subTest(section=section):
                entries = _entries_by_name(self.catalog.get(section), section)
                actual_files = sorted(str(p.relative_to(REPO_ROOT)) for p in kas_dir.glob("*.yml"))
                catalog_files = [entry["kas_file"] for entry in entries.values()]
                self.assertEqual(
                    sorted(catalog_files),
                    actual_files,
                    f"catalog.yaml {section} must map 1:1 to {kas_dir.relative_to(REPO_ROOT)}/*.yml",
                )

    def test_machine_support_tiers_and_verified_evidence(self) -> None:
        machines = _entries_by_name(self.catalog.get("machines"), "machines")
        for name, entry in machines.items():
            with self.subTest(machine=name):
                tier = entry.get("support_tier")
                self.assertIn(tier, VALID_SUPPORT_TIERS)
                evidence = entry.get("verified_evidence")
                if tier != "verified":
                    self.assertFalse(
                        evidence or entry.get("verified_commit") or entry.get("verified_date"),
                        f"Non-verified machine {name!r} must not carry verified evidence",
                    )
                    continue

                ev = evidence if isinstance(evidence, dict) else {}
                commit = entry.get("verified_commit") or ev.get("verified_commit")
                date_val = entry.get("verified_date") or ev.get("verified_date")
                self.assertRegex(str(commit or ""), HEX_SHA40_RE)
                if isinstance(date_val, (datetime.date, datetime.datetime)):
                    self.assertTrue(date_val.isoformat())
                else:
                    self.assertTrue(isinstance(date_val, str) and date_val.strip())

    def test_layer_deps_match_kas_dump(self) -> None:
        layers = _entries_by_name(self.catalog.get("layers"), "layers")
        for name, entry in layers.items():
            with self.subTest(layer=name):
                dumped = kas_dump_offline([entry["kas_file"]], REPO_ROOT)
                resolved = _resolved_layer_names(dumped) - {name}
                declared = {_normalize_layer_dep(d) for d in entry.get("layer_deps") or []}
                self.assertEqual(
                    declared - CORE_LAYER_ALIASES,
                    resolved - CORE_LAYER_ALIASES,
                    f"layers.{name}.layer_deps drifted from kas dump of {entry['kas_file']}",
                )

    def test_feature_tokens_layer_deps_and_knobs_match_implementation(self) -> None:
        features = _entries_by_name(self.catalog.get("features"), "features")
        metadata = "\n".join(
            p.read_text(encoding="utf-8", errors="ignore")
            for p in (REPO_ROOT / "meta-yoctokit").rglob("*")
            if p.is_file() and p.suffix != ".pyc"
        )
        for name, entry in features.items():
            with self.subTest(feature=name):
                kas_file = entry["kas_file"]
                raw_kas = (REPO_ROOT / kas_file).read_text(encoding="utf-8")
                match = YOCTOKIT_FEATURE_TOKEN_RE.search(raw_kas)
                self.assertIsNotNone(match, f"{kas_file} missing YOCTOKIT_FEATURES += token")
                self.assertEqual(entry.get("bitbake_token"), match.group(1))

                dumped = kas_dump_offline([kas_file], REPO_ROOT)
                resolved = _resolved_layer_names(dumped) - {"meta", "meta-yoctokit"}
                declared = {_normalize_layer_dep(d) for d in entry.get("layer_deps") or []}
                self.assertEqual(
                    declared - CORE_LAYER_ALIASES,
                    resolved,
                    f"features.{name}.layer_deps drifted from kas dump of {kas_file}",
                )

                for knob in entry.get("knobs") or []:
                    self.assertRegex(
                        metadata,
                        rf"\b{re.escape(knob)}\b",
                        f"features.{name} knob {knob!r} not found in meta-yoctokit/",
                    )


if __name__ == "__main__":
    unittest.main()
