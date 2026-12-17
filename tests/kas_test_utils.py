"""Shared helpers for offline KAS configuration tests."""

from __future__ import annotations

import copy
import json
import shutil
import subprocess
from pathlib import Path
from typing import Any

_KAS_DUMP_CACHE: dict[tuple[tuple[str, ...], str], dict[str, Any]] = {}


def kas_dump_offline(files: list[str], cwd: Path) -> dict[str, Any]:
    """Resolve one or more KAS YAML files completely offline via `kas dump`.

    Skips repository checkout and setup so no network access or git clones
    occur, and returns the parsed JSON configuration dictionary.
    """
    if not files:
        raise ValueError("files must contain at least one KAS YAML path")

    cache_key = (tuple(files), str(cwd.resolve()))
    cached = _KAS_DUMP_CACHE.get(cache_key)
    if cached is not None:
        return copy.deepcopy(cached)

    kas_bin = shutil.which("kas")
    if not kas_bin:
        raise FileNotFoundError("`kas` executable not found on PATH")

    config_arg = ":".join(files)
    cmd = [
        kas_bin,
        "dump",
        "--skip",
        "finish_setup_repos",
        "--skip",
        "repos_checkout",
        "--format",
        "json",
        config_arg,
    ]
    proc = subprocess.run(
        cmd,
        cwd=str(cwd),
        capture_output=True,
        text=True,
        check=False,
    )
    if proc.returncode != 0:
        raise RuntimeError(
            f"kas dump failed (exit {proc.returncode}) for {config_arg!r}:\n"
            f"STDOUT:\n{proc.stdout}\n"
            f"STDERR:\n{proc.stderr}"
        )
    try:
        data = json.loads(proc.stdout)
    except json.JSONDecodeError as exc:
        raise RuntimeError(
            f"kas dump returned invalid JSON for {config_arg!r}: {exc}\n"
            f"STDOUT:\n{proc.stdout}\n"
            f"STDERR:\n{proc.stderr}"
        ) from exc

    if not isinstance(data, dict):
        raise RuntimeError(
            f"kas dump returned non-object JSON ({type(data).__name__}) for {config_arg!r}"
        )
    _KAS_DUMP_CACHE[cache_key] = data
    return copy.deepcopy(data)


def enabled_layers(dumped: dict[str, Any], repo_name: str) -> set[str]:
    """Return the set of enabled layer keys for a repo in a dumped KAS config."""
    repos = dumped.get("repos") or {}
    repo = repos.get(repo_name) or {}
    layers = repo.get("layers") or {}
    return {
        layer_name
        for layer_name, state in layers.items()
        if state not in ("disabled", "excluded")
    }
