---
name: yoctokit-add-bsp
description: Add a vendor or community BSP for a Yocto Wrynose board not in YoctoKit's catalog.yaml, covering layer discovery, compatibility verification, human approval, and kas/product.yml integration.
---

# Add a Vendor BSP

Use this skill in a YoctoKit **customer repository** when the target board is
not one of YoctoKit's maintained machines. All edits happen in the customer
repo (`kas/product.yml`, an optional `kas/machine.yml`, `meta-<product>/`).
Never clone into, edit, or modify anything under `sources/`; kas owns that tree.

Human reference: `sources/yoctokit/docs/adding-a-bsp.md`.

## Phase 1 – Check the catalog first

1. Read `sources/yoctokit/catalog.yaml` (gitignored checkout of the pinned
   YoctoKit). If the board is already maintained (`qemuarm64`, `qemux86-64`,
   `genericx86-64`, `raspberrypi4-64`, `raspberrypi5`), stop: include its
   existing `kas/machines/<machine>.yml` from the `yoctokit` repo instead.
2. Ask the user for:
   - the board name,
   - the SoC family (for example NXP i.MX8MP, TI AM62x, STM32MP1, RK3588),
   - whether they already have a preferred upstream BSP git URL.

## Phase 2 – Live discovery

YoctoKit ships no BSP registry; discover the layer live.

- If the user gave no git URL, query the OpenEmbedded Layer Index API at
  `https://layers.openembedded.org/layerindex/api/`, restricted to the
  `wrynose` branch:

  ```bash
  api=https://layers.openembedded.org/layerindex/api
  curl -s "$api/branches/?filter=name:wrynose"
  curl -s "$api/machines/?filter=name:<machine>"        # exact MACHINE names
  curl -s "$api/layerBranches/?filter=branch__name:wrynose"
  curl -s "$api/layerItems/?filter=name:<layer>"        # vcs_url of the layer
  ```

  Map the machine's `layerbranch` to its `layerItem` to get the repository URL,
  layer subdirectory (`vcs_subdir`), and exact `MACHINE` name.
- If the board is absent from the `wrynose` Layer Index (for example a
  vendor-hosted BSP on GitHub/GitLab), confirm the canonical upstream git URL
  with the user before cloning anything.

## Phase 3 – Isolated metadata inspection

Work only in a scratch directory, never inside `sources/`.

```bash
git ls-remote <url> refs/heads/wrynose        # must exist; record the 40-character SHA
tmp=$(mktemp -d)
git clone --depth 1 --filter=blob:none --sparse --branch wrynose <url> "$tmp/bsp"
git -C "$tmp/bsp" sparse-checkout set conf     # or <layer-subdir>/conf
git -C "$tmp/bsp" rev-parse HEAD               # must equal the recorded SHA
```

- The inspected `HEAD` must equal the SHA recorded from `git ls-remote`. If
  the branch moved in between, discard the scratch clone and repeat Phase 3;
  only the commit actually inspected may be presented for approval and pinned.

- If no `wrynose` branch exists, stop and ask the user. Never override
  `LAYERSERIES_COMPAT` blindly and never silently fall back to an older Yocto
  series.
- Inspect `conf/layer.conf`:
  - `LAYERSERIES_COMPAT_*` must include `wrynose`,
  - `LAYERDEPENDS_*` (dependency layers),
  - `BBFILE_PRIORITY_*`,
  - layer subpath (`.` or a subdirectory) for the kas `layers:` entry.
- Inspect `conf/machine/<machine>.conf` and its included `.inc` files: exact
  `MACHINE`, `LICENSE_FLAGS` / firmware requirements, bootloader (`u-boot`,
  `grub-efi`, ...), kernel provider, default `IMAGE_FSTYPES` and `WKS_FILE`.
- Clean up: `rm -rf "$tmp"`.

## Phase 4 – Dependency mapping and human approval

- Map every `LAYERDEPENDS_*` entry onto existing YoctoKit includes
  (`sources/yoctokit/kas/layers/*.yml`, for example `meta-oe`, `meta-python`,
  `meta-networking`, `meta-filesystems`) wherever they overlap, so pins stay
  consistent with YoctoKit. Do not re-declare those repos.
- Repeat Phase 3 for every additional third-party layer (for example
  `meta-arm` or vendor companion layers) so each external repo has a verified
  `wrynose` branch and 40-character SHA.
- Present a summary and wait for explicit human approval before editing any
  file:
  - repo URL(s), branch, 40-character SHA(s), layer subpaths,
  - `MACHINE`,
  - layer priority notes (`meta-yoctokit` uses `6`; vendor layers vary),
  - any `LICENSE_FLAGS_ACCEPTED` or vendor EULA flags required.
- Never add commercial or firmware flags to `LICENSE_FLAGS_ACCEPTED` without
  explicit human approval of each flag.

## Phase 5 – Integrate and verify

In the customer `kas/product.yml` (or a customer-owned `kas/machine.yml`
included by it):

- Remove any YoctoKit `kas/machines/*.yml` include and set `machine: <board>`.
- Add the pinned repos:

  ```yaml
  repos:
    <bsp-repo>:
      url: <url>
      branch: wrynose
      commit: <40-character sha>
      path: sources/<bsp-repo>
      layers:
        <layer-subpath>:
  ```

- Include required `kas/layers/*.yml` fragments from the `yoctokit` repo.
- Put board-specific settings under the `local_conf_header` key
  `90-product-bsp` (for example approved `LICENSE_FLAGS_ACCEPTED += "<flag>"`).
- If the product enables `rauc`, set `YOCTOKIT_RAUC_CUSTOM_BOARD = "1"` only
  once board-specific bootloader and slot integration are ready. See
  `sources/yoctokit/docs/rauc-updates.md` and the `rauc-qemuarm64` (U-Boot) /
  `rauc-qemux86-64` (GRUB) reference profiles.

Verify:

```bash
./scripts/build.sh --dry-run build
./scripts/build.sh checkout
./scripts/build.sh shell -- -c "bitbake -p"
./scripts/build.sh shell -- -c "bitbake-layers show-layers"
./scripts/build.sh shell -- -c "bitbake-layers show-overlayed"
```

Ask before starting a full build. Treat the board as verified only after it
boots on hardware.
