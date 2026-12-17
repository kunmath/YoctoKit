# Agent Instructions (YoctoKit maintainers)

This file is for working on YoctoKit itself. Customer product repos have their
own `AGENTS.md` (see `examples/starter/AGENTS.md`).

## Layout

- `kas/` – composition: `base.yml`, `machines/`, `features/`, `layers/`, and
  `repos/` (upstream pins, 40-char SHAs, `layers: {}`).
- `meta-yoctokit/` – the BitBake layer (distro includes, classes, recipes,
  `lib/yoctokit` Python helpers, `dynamic-layers/`).
- `scripts/` – `yoctokit-kas.sh`, `run-qemu.sh`, `gen-dev-keys.sh`, `validate.sh`.
- `skills/` – agent skills shipped to customers via `sources/yoctokit/skills/`.
- `docs/` – design and operational guides.
- `examples/starter/` – customer repo template (not part of CI).
- `tests/` – Tier 0 tests and `tests/verify_starter_local.sh`.
- [catalog.yaml](catalog.yaml) – machine-readable inventory.

## Invariants

- Yocto **Wrynose** only: `LAYERSERIES_COMPAT_yoctokit = "wrynose"`, BitBake
  2.18, kas 5.5 (schema `version: 23`).
- Zero `.bbappend` files outside `meta-yoctokit/dynamic-layers/`, and every
  dynamic bbappend gates itself on enabled features with parse-time `:=`.
- No global `INHERIT` in `layer.conf`.
- `local_conf_header` keys: `10-yoctokit-base`, `20-yoctokit-machine-*`,
  `30-yoctokit-feature-*`; `90-product` is reserved for customers.
- Dev mode is command-time only (`--dev` or `YOCTOKIT_DEV=1`); kas files keep
  `YOCTOKIT_DEV: "0"`.
- Recipes using local files set `S = "${UNPACKDIR}"`.

## `catalog.yaml` truthfulness

Every machine, layer, and feature entry must map 1:1 to a kas file, and every
statement must match the implementation. Mark `support_tier: verified` only for
exact machine × profile combinations that passed Tier 2 on a recorded commit.

## Verification

```bash
./scripts/validate.sh --ci       # Tier 0, runs in GitHub Actions
./scripts/validate.sh --parse    # Tier 1, runs in GitHub Actions: BitBake parse + yocto-check-layer
./scripts/validate.sh --full     # Tier 2, local: builds, QEMU, RAUC A/B
bash tests/verify_starter_local.sh
```

Run `--ci` before every commit, and `--parse` before pin bumps or releases
(see [skills/yoctokit-update-pins/SKILL.md](skills/yoctokit-update-pins/SKILL.md)).
