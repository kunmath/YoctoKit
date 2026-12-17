---
name: yoctokit-dev
description: Day-2 development in a YoctoKit customer product repository (Yocto Wrynose, kas 5.5). Covers reading the pinned catalog, toggling features, product overrides, Wrynose recipe conventions, BitBake diagnostics, and mandatory human approval gates.
---

# YoctoKit Development (Day 2)

This skill is version-matched: it lives at `sources/yoctokit/skills/` in the
customer repo and describes exactly the pinned YoctoKit commit.

## Ground rules

1. **Read the catalog first.** Open `sources/yoctokit/catalog.yaml` directly
   with a file read (it is gitignored, so repo search tools may skip it). It
   lists every machine, layer, and feature, their kas files, knobs, conflicts,
   distro side effects, and license flags.
2. **Never edit files under `sources/`.** Everything there is fetched and pinned
   by kas; `scripts/build.sh` refuses to run with a dirty `sources/yoctokit`.
   Customize via `kas/product.yml` and `meta-<product>/` (including
   `.bbappend` files in the product layer).
3. Do not commit `build/`, `build-dev/`, `sources/`, `keys/`, or `.yoctokit/`.
4. Development mode is command-time only: `./scripts/build.sh --dev build` or
   `YOCTOKIT_DEV=1`. Never commit `YOCTOKIT_DEV` or `YOCTOKIT_FEATURES += "dev"`.

## Toggling features

Preferred: add or remove a kas include in `kas/product.yml`:

```yaml
header:
  includes:
    - repo: yoctokit
      file: kas/features/ro-rootfs.yml
```

Feature kas files pull their own layers (for example `containers` adds
`meta-virtualization` and the `meta-openembedded` sublayers). Check
`conflicts` and `distro_side_effects` in the catalog first (`weston` adds
`pam` distro-wide; `rauc-qemux86-64` is only valid on `qemux86-64`).

Alternative for distro-owned features: in `meta-<product>/conf/distro/<product>.conf`
add `YOCTOKIT_FEATURES += "<name>"` **before**
`require conf/distro/include/yoctokit-base.inc`. Late additions are rejected
at parse time. Never use a hard `YOCTOKIT_FEATURES =`.

## Product overrides and precedence

- kas emits `local_conf_header` blocks in alphabetical key order. YoctoKit uses
  `10-yoctokit-base`, `20-yoctokit-machine-*`, `30-yoctokit-feature-*`; put
  product settings under keys starting with `90-product` so they come last.
- `local.conf` is parsed **before** the distro configuration. A hard `=` in a
  distro or feature `.inc` therefore wins over `local.conf`. YoctoKit uses hard
  `=` for only two variables, each backed by a `?=` knob you override instead:
  - `CONTAINER_PROFILE` → set `YOCTOKIT_CONTAINER_PROFILE` (default `podman`).
  - `WKS_FILE` (with `rauc-qemux86-64`) → set `YOCTOKIT_RAUC_WKS`.
- Everything else (`EFI_PROVIDER`, `QB_DRIVE_TYPE`, `YOCTOKIT_DATA_LABEL`, ...)
  uses `?=` and can be set directly in a `90-product` block.

## Adding recipes (Wrynose conventions)

- Local `file://` sources unpack into `${UNPACKDIR}`; recipes using only local
  files set `S = "${UNPACKDIR}"` (never `${WORKDIR}`).
- Use `LAYERSERIES_COMPAT_<layer> = "wrynose"` in product and BSP layers.
- Enable systemd units with `inherit systemd` and `SYSTEMD_SERVICE:${PN}`.
- Add packages to the image recipe (`IMAGE_INSTALL:append`) or a product
  packagegroup, not via `local.conf`.
- Vendor BSPs: use `sources/yoctokit/skills/yoctokit-add-bsp/SKILL.md`.

## Diagnosing BitBake failures

Run commands inside the build environment with `./scripts/build.sh shell`.

- Read the failing task log: `build/tmp/work/<arch>/<recipe>/<ver>/temp/log.do_<task>`.
- `bitbake -e <recipe> | grep -E '^(VAR|S|WORKDIR)='` – final value of a
  variable.
- `bitbake -e <recipe> | grep -B20 '^VAR='` – the `# $VAR` comment block
  above the final value shows its assignment history (each file, line, and
  operator that set or appended it).
- `bitbake -g <image>` – writes `task-depends.dot` to explain why a package is
  pulled in.
- `oe-pkgdata-util find-path /usr/bin/foo`, `oe-pkgdata-util list-pkg-files <pkg>`,
  `oe-pkgdata-util lookup-recipe <pkg>` – which package/recipe owns a file.
- `rm_work` is opt-in. If it is enabled, keep a recipe's work directory with
  `RM_WORK_EXCLUDE += "<recipe>"` in a `90-product` block while debugging.
- YoctoKit parse-time errors (`yoctokit-sanity`) name the offending variable and
  the fix; read them literally before changing anything.

## Human approval gates

Stop and ask the user for explicit approval, describing exactly what will
happen, before any of these actions:

- **Flashing disks** or writing images to SD cards, USB sticks, eMMC, or any
  block device (`dd`, `bmaptool`, `wic write`).
- **Overwriting signing keys** or certificates (`gen-dev-keys.sh --force`,
  replacing RAUC keys, keyrings, or `authorized_keys`).
- **Deleting caches** or build state: `DL_DIR`, `SSTATE_DIR`, the shared
  `~/.cache/yoctokit` directory, `build/`, `build-dev/`, or `./scripts/build.sh clean`.
- **Accepting commercial licenses** via `LICENSE_FLAGS_ACCEPTED`, including the
  Raspberry Pi Wi-Fi/Bluetooth firmware flag `synaptics-killswitch`. The user
  must read and accept the license themselves.
- **Changing production security or update policy**: SSH login policy, RAUC
  keyrings or `YOCTOKIT_RAUC_KEYRING_MANAGED`, compatible strings, slot layout,
  read-only rootfs, or anything that could brick deployed devices.
- Starting a cold full build (hours, about 90 GB of disk) on a shared machine.
