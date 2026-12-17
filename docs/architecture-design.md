# YoctoKit v0.1 — Architecture & Design Specification

**Status:** Ready for implementation (verified against Wrynose 6.0 / BitBake 2.18 / KAS 5.5)
**Yocto Baseline:** Yocto Project 6.0 "Wrynose" (LTS) / BitBake 2.18
**Build Composition:** KAS 5.5 (schema `version: 23`, `build_system: openembedded`, `KAS_IMAGE_VERSION=5.5`)
**Target Branch:** `main` (tracking Yocto Wrynose / `LAYERSERIES_COMPAT = "wrynose"` until additional releases are supported)
**Canonical Repository URL:** `https://github.com/kunmath/YoctoKit.git` (forks/mirrors substitute their own URL in customer `kas/product.yml`)

---

## 1. Purpose, Audience & Non-Negotiable Constraints

YoctoKit provides a minimal, reproducible, customer-owned baseline for building embedded Linux distributions with Yocto and coding agents.

- **Target audience:** Embedded developers who want to build a custom Linux distro for a product without first mastering Yocto's full learning curve.
- **Core thesis:** Coding agents can configure, extend, build, and diagnose Yocto projects effectively *if* the project starts from a predictable, conventional, well-documented baseline.
- **Hard constraints (from [idea.md](idea.md)):**
  - **Customer ownership & zero lock-in:** The customer owns their top-level KAS config, their `meta-<product>` layer, their distro/machine/image/update choices, and their build outputs. Because `meta-yoctokit` is open source and uses only standard Yocto/KAS mechanisms, a customer can keep it pinned, vendor/fork the layer into their own repo, or migrate off it incrementally without any proprietary runtime or parallel build system.
  - **Standard Yocto & KAS only:** KAS + BitBake remain the build and configuration tools. Containers (`kas-container`) are supported as an option, never a mandatory dependency.
  - **Single shared layer:** `meta-yoctokit` is the sole YoctoKit layer (`LAYERDEPENDS_yoctokit = "core"`).
  - **Minimal by default, opt-in features:** Optional upstream layers and features are never forced into minimal builds.
  - **Product-agnostic core:** YoctoKit never registers or references downstream customer products.

---

## 2. Repository Topology (Monorepo)

All v0.1 artifacts live in the single `YoctoKit` repository (on the `main` branch) so the layer, KAS fragments, showcase starter template, helper scripts, catalog, and agent skills remain version-locked together.

```text
YoctoKit/
├── .gitignore                        # Ignores sources/, build/, build-dev/, keys/, .yoctokit/, __pycache__/
├── SECURITY.md                       # Security reporting policy (required by yocto-check-layer test_security)
├── kas/
│   ├── base.yml                      # Core Wrynose (bitbake, oe-core, meta-yoctokit) + shared defaults
│   ├── repos/                        # Single source of truth for pinned upstream URLs, branches, 40-char SHAs
│   │   ├── bitbake.yml
│   │   ├── openembedded-core.yml
│   │   ├── meta-yocto.yml
│   │   ├── meta-openembedded.yml
│   │   ├── meta-raspberrypi.yml
│   │   ├── meta-rauc.yml
│   │   └── meta-virtualization.yml
│   ├── layers/                       # Transitive layer-dependency fragments matching upstream LAYERDEPENDS
│   │   ├── meta-yocto-bsp.yml
│   │   ├── meta-oe.yml
│   │   ├── meta-python.yml
│   │   ├── meta-networking.yml
│   │   ├── meta-filesystems.yml
│   │   ├── meta-raspberrypi.yml
│   │   ├── meta-rauc.yml
│   │   └── meta-virtualization.yml
│   ├── machines/                     # Maintained machine targets
│   │   ├── qemuarm64.yml
│   │   ├── qemux86-64.yml
│   │   ├── genericx86-64.yml
│   │   ├── raspberrypi4-64.yml
│   │   └── raspberrypi5.yml
│   └── features/                     # Opt-in feature fragments (dev mode is command-time via YOCTOKIT_DEV=1 / --dev)
│       ├── ssh.yml
│       ├── networking.yml
│       ├── ro-rootfs.yml
│       ├── containers.yml
│       ├── cve.yml
│       ├── weston.yml
│       ├── rauc.yml
│       └── rauc-qemux86-64.yml       # Opt-in reference A/B boot profile for qemux86-64 (GRUB-EFI + OVMF)
├── meta-yoctokit/                    # Single shared Yocto layer (ZERO non-dynamic .bbappend files!)
│   ├── README                        # Layer README with maintainer, patch instructions, email (test_readme)
│   ├── conf/
│   │   ├── layer.conf                # Clean layer registration, addpylib, BBFILES_DYNAMIC (no global INHERIT)
│   │   └── distro/
│   │       ├── yoctokit.conf         # Thin starter distro (sets DISTRO/TARGET_VENDOR/SDK_VENDOR)
│   │       └── include/
│   │           ├── yoctokit-base.inc # Composable distro foundation (?= / ??= defaults)
│   │           └── features/         # dev.inc, ssh.inc, networking.inc, ro-rootfs.inc,
│   │                                 # containers.inc, cve.inc, weston.inc, rauc.inc, rauc-qemux86-64.inc
│   ├── lib/
│   │   └── yoctokit/                 # Registered via addpylib ${LAYERDIR}/lib yoctokit (no top-level bb import)
│   │       ├── __init__.py
│   │       ├── sanity.py             # Config & prod-image safety validation helpers (Tier 0 unit-testable)
│   │       └── rauc_qa.py            # RAUC system.conf & multi-cert PEM keyring/cert QA (Tier 0 unit-testable)
│   ├── classes-global/
│   │   └── yoctokit-sanity.bbclass   # Inherited from yoctokit-base.inc (ConfigParsed validation)
│   ├── classes-recipe/
│   │   ├── yoctokit-image.bbclass    # Scoped image types/WKS/grub.cfg checksums, authorized_keys, prod SkipRecipe
│   │   ├── yoctokit-rauc-bundle.bbclass # Reusable RAUC bundle class + :True signing checksums + cert QA
│   │   └── rauc-config-qa.bbclass    # Image QA class (activated via IMAGE_CLASSES; skips non-RAUC images)
│   ├── files/
│   │   └── wic/                      # Standard OE-Core WKS_SEARCH_PATH (${BBPATH}/files/wic)
│   │       ├── yoctokit-rauc-qemux86-64.wks.in
│   │       └── yoctokit-rauc-grub.cfg # Custom A/B GRUB config passed via bootloader --configfile
│   ├── recipes-core/
│   │   ├── images/
│   │   │   └── yoctokit-image-minimal.bb
│   │   ├── packagegroups/            # packagegroup-yoctokit-{base,dev,ssh,networking}.bb
│   │   ├── yoctokit-wifi-defaults/   # Optional WLAN DHCP .network unit (installed only by networking feature)
│   │   └── yoctokit-data-mount/      # /data dir + mount unit, device timeout drop-in, data-init, unit drop-ins
│   └── dynamic-layers/               # Activated via BBFILES_DYNAMIC + double-gated on DISTRO/YOCTOKIT_FEATURES
│       ├── raspberrypi/              # Gated linux-raspberrypi container kernel .cfg adapter
│       ├── rauc/                     # packagegroup-yoctokit-rauc, gated rauc-conf.bbappend (FILESEXTRAPATHS +
│       │                             # system.conf.in), SkipRecipe-gated yoctokit-rauc-grub-conf (/boot/efi +
│       │                             # grubenv + boot-efi.mount + virtual-grub-bootconf), SkipRecipe-gated
│       │                             # yoctokit-update-bundle.bb (relies on upstream meta-rauc linux-yocto cfg)
│       └── virtualization/           # packagegroup-yoctokit-containers (delegating to upstream packagegroups)
├── scripts/
│   ├── yoctokit-kas.sh               # Shared kas / kas-container runner (cache, --build-dir, local override)
│   ├── run-qemu.sh                   # Boot qemuarm64 / qemux86-64 via runqemu (ext4/OVMF, host SSH forwarding)
│   ├── gen-dev-keys.sh               # Generate throwaway UNOFFICIAL-DEV RAUC signing keys
│   └── validate.sh                   # Tier 0 (GitHub Actions CI) + Tier 1/2 (local maintainer) validation driver
├── tests/                            # Host unit tests for KAS, metadata helpers, scripts, catalog, skills/docs
├── skills/
│   ├── yoctokit-bootstrap/SKILL.md   # Installable Day-0 skill for bootstrapping a customer repo
│   ├── yoctokit-dev/SKILL.md         # Version-matched Day-2 engineering & debugging skill
│   ├── yoctokit-update-pins/SKILL.md # Safe upstream & YoctoKit pin-bumping workflow
│   └── yoctokit-qemu-test/SKILL.md   # Repeatable QEMU boot & RAUC A/B validation workflow
├── examples/
│   └── starter/                      # Showcase customer repo template (outside GitHub Actions CI)
├── catalog.yaml                      # Structured manifest of machines, layers, features, knobs & support tiers
├── docs/                             # Architecture, idea, implementation plan, and focused how-to guides
├── .github/workflows/ci.yml          # Fast (~1-3 min) GitHub Actions Tier 0 static validation
└── AGENTS.md                         # Maintainer instructions for YoctoKit itself
```

---

## 3. Customer Consumption Contract

A downstream customer repository remains conventional, self-contained, and completely owned by the customer:

```text
my-product/
├── kas/
│   └── product.yml                  # Customer-owned top-level KAS file (prod by default; dev via --dev / YOCTOKIT_DEV=1)
├── meta-my-product/                 # Customer layer (LAYERDEPENDS = "core yoctokit")
│   ├── conf/
│   │   ├── layer.conf
│   │   └── distro/my-product.conf   # Requires yoctokit-base.inc; customer owns DISTRO identity from Day 1
│   └── recipes-*/                   # Customer images, apps, BSP appends
├── scripts/
│   └── build.sh                     # Thin shim (~35 lines) pinning KAS_IMAGE_VERSION & delegating to yoctokit-kas.sh
├── .gitignore                       # Ignores build/, build-dev/, sources/, keys/, .yoctokit/
└── AGENTS.md                        # Directs agents explicitly to gitignored sources/yoctokit/{catalog.yaml,skills/}
```

### Top-Level Customer KAS Files

> **Required repo key (`yoctokit`):** `kas/base.yml` enables `repos.yoctokit.layers.meta-yoctokit`. Customer KAS files **must** declare the YoctoKit repository under the key `yoctokit` (so `repos.yoctokit` merges cleanly with `kas/base.yml`).

```yaml
# kas/product.yml
header:
  version: 23
  includes:
    - repo: yoctokit
      file: kas/base.yml
    - repo: yoctokit
      file: kas/machines/qemuarm64.yml
    - repo: yoctokit
      file: kas/features/ssh.yml

distro: my-product
target: my-product-image

repos:
  yoctokit:
    url: https://github.com/kunmath/YoctoKit.git
    branch: main
    commit: <pinned-40-char-sha>
    path: sources/yoctokit
    layers:
      meta-yoctokit:

  # No url/path: KAS resolves this to the repo containing product.yml,
  # so git worktrees and alternate checkouts build their own meta-my-product.
  my-product:
    layers:
      meta-my-product:
```

### Production vs. Development Build Isolation (`build/` vs `build-dev/` + `-dev` Suffix)
- **Command-time activation (never committed in a project file):** Dev mode is enabled only at build-command invocation via `./scripts/build.sh --dev build` or `YOCTOKIT_DEV=1` — never by editing `kas/product.yml` or committing a dev toggle file. This eliminates the risk of accidentally pushing a dev switch that silently turns subsequent production builds into dev builds.
- **KAS `env:` forwarding:** `kas/base.yml` declares `env: { YOCTOKIT_DEV: "0" }`, which defaults `YOCTOKIT_DEV` to `"0"` (production) whenever unset and forwards `YOCTOKIT_DEV=1` via `BB_ENV_PASSTHROUGH_ADDITIONS` when passed on the command line (working identically with `scripts/build.sh --dev` and raw `kas`/`kas-container`).
- **Separate build directories, `-dev` artifact suffixes, shared caches:**
  - Production (default): `./scripts/build.sh build` (or `KAS_BUILD_DIR="$PWD/build" kas build kas/product.yml`) → `YOCTOKIT_DEV=0`, builds in `build/`, normal artifact names (`<image>-<machine>.rootfs.ext4`, `<bundle>-<machine>.raucb`).
  - Development: `./scripts/build.sh --dev build` (or `YOCTOKIT_DEV=1 KAS_BUILD_DIR="$PWD/build-dev" kas build kas/product.yml`) → `YOCTOKIT_DEV=1`, isolates `TMPDIR` and `deploy/` in `build-dev/`, activates `:yoctokit-dev` + `features/dev.inc`, and appends a `-dev` suffix to image and RAUC bundle artifacts (`<image>-<machine>.rootfs-dev.ext4`, `<image>-<machine>.rootfs-dev.wic`, `<bundle>-<machine>-dev.raucb`).
  - Both share host `DL_DIR`, `SSTATE_DIR`, `KAS_REPO_REF_DIR`, and `BB_HASHSERVE_DB_DIR`, while keeping `TMPDIR`, package feeds, and `deploy/` completely isolated and avoiding duplicating every `*-image-dev.bb` / `*-bundle-dev.bb` recipe.
- **No committed dev toggle:** `yoctokit-sanity` rejects `"dev"` in `YOCTOKIT_FEATURES` whenever `YOCTOKIT_DEV != "1"`, blocking accidental `YOCTOKIT_FEATURES += "dev"` commits in `kas/product.yml` or `distro.conf`.
- **Note on concurrency:** Separate build directories share `sources/`. Concurrent builds on different branch pins must use separate git worktrees.

### Lifecycle Operations
- **Day-0 onboarding:** Primary path is installing `skills/yoctokit-bootstrap` into the developer's coding agent, which scaffolds the customer repo (including `meta-<product>/conf/distro/<product>.conf` and `kas/product.yml`) and runs the initial `kas checkout`. `examples/starter/` serves as the human showcase and copyable reference.
- **Upgrading baselines without version skew (`scripts/build.sh` thin bootstrap contract):**
  `scripts/build.sh` stays genuinely thin (~35 lines) and avoids any `kas dump` network/mutation side effects:
  1. **Local override (`YOCTOKIT_DIR` set):** refuse if `CI=true`, verify `$YOCTOKIT_DIR/scripts/yoctokit-kas.sh` exists, and `exec "$YOCTOKIT_DIR/scripts/yoctokit-kas.sh" "$@"` directly without touching the remote.
  2. **Dirty-tree protection:** if `sources/yoctokit` exists and has uncommitted changes (`git -C sources/yoctokit status --porcelain` non-empty), fail fast with an actionable error forbidding edits under `sources/yoctokit` (preventing KAS from skipping checkout and running stale scripts).
  3. **`--dry-run` (strictly read-only, zero network):** never invokes `kas` or mutates `sources/yoctokit`. Reads the effective pin purely from local YAML (`kas/product.lock.yml` `overrides.repos.yoctokit.commit` taking precedence over `kas/product.yml` `repos.yoctokit.commit`). If `sources/yoctokit/scripts/yoctokit-kas.sh` exists, prints a clear pin-mismatch notice plus the planned `checkout` command whenever `sources/yoctokit` HEAD differs from the pin, then delegates with `--dry-run` (leaving HEAD untouched); otherwise prints the planned `checkout` + `exec` command.
  4. **Normal runs (non-`--dry-run`):** runs the idempotent `KAS_IMAGE_VERSION=5.5 <kas-container|kas> checkout kas/product.yml` using the **exact same `KAS_BUILD_DIR` (honoring `--dev` / `YOCTOKIT_DEV=1` and `--build-dir`) and `YOCTOKIT_DEV` value** as the main command (preventing `checkout` from overwriting `build/conf` with dev config, while honoring `kas/product.lock.yml` natively and updating `sources/yoctokit` using shared `KAS_REPO_REF_DIR`), and then `exec sources/yoctokit/scripts/yoctokit-kas.sh "$@"` so the newly checked-out helper, `catalog.yaml`, and `skills/` always match the pinned commit immediately.
- **Local YoctoKit development (`YOCTOKIT_DIR`):**
  - Setting `YOCTOKIT_DIR=/path/to/YoctoKit` causes `yoctokit-kas.sh` to generate a temporary customer-local overlay at a gitignored repo-local path **`.yoctokit/local.yml`** (inside the customer repository regardless of any out-of-tree `--build-dir`, satisfying KAS 5.5's `IncludeHandler.ensure_from_same_repo()` rule!) conforming strictly to KAS 5.5 `schema-kas.json`:
    ```yaml
    header:
      version: 23

    repos:
      yoctokit:
        url: null
        branch: null
        path: /yoctokit   # or absolute $YOCTOKIT_DIR in native mode

    overrides:
      repos:
        yoctokit:
          branch: null
          commit: null
    ```
    *Schema detail:* In KAS 5.5, `repos.<id>.commit` and `overrides.repos.<id>.url` are strictly `type: string` (not nullable). Setting `repos.yoctokit.url: null` disables KAS version-control operations (`disable_operations = True`), making any inherited `repos.yoctokit.commit` inert, while `overrides.repos.yoctokit.{branch,commit}: null` neutralizes lockfiles. If the input configuration contains `overrides.repos.yoctokit.url`, `yoctokit-kas.sh` detects it and exits non-zero with a clear diagnostic rather than emitting an invalid schema file.
  - In container mode, `yoctokit-kas.sh` passes `--runtime-args "-v ${YOCTOKIT_DIR}:/yoctokit:ro"` and points `path: /yoctokit`.
  - Hard-refused with non-zero exit when `CI=true`, and refused in container mode if `${YOCTOKIT_DIR}/.git` is a git worktree pointer file resolving outside `${YOCTOKIT_DIR}`.
- **Zero lock-in exit path:** Keep `meta-yoctokit` pinned (standard open-source Yocto metadata), or vendor `meta-yoctokit` and inline the `kas/repos/*.yml` pins directly into the customer repo. Layer priorities (e.g. `meta-raspberrypi` uses priority `9`) should be chosen per-project rather than assuming any fixed number beats every vendor BSP.

---

## 4. KAS Architecture & Transitive Layer Dependencies

Yocto 6.0 Wrynose retired the `poky` combo-layer repository in favor of separate `bitbake`, `openembedded-core`, and `meta-yocto` repositories. Because `oe-init-build-env` locates BitBake at `$OEROOT/../bitbake`, the sibling layout `sources/openembedded-core` + `sources/bitbake` is load-bearing and preserved consistently across all configs.

YoctoKit uses a 3-tier KAS include graph:

1. **`kas/repos/<repo>.yml` (Pin Layer):**
   - Declares `url`, `branch`, exact 40-char `commit`, `path: sources/<repo>`, and `layers: {}` (enables zero layers in KAS 5.5 `Repo.factory`, pinned and verified directly against `kas.repos.Repo.factory` in Tier 0 because the schema prose describes empty dicts ambiguously).
   - Single source of truth for every upstream repository pin—eliminating pin drift across features and machines.
2. **`kas/layers/<layer>.yml` (Dependency Layer):**
   - Includes its `kas/repos/<repo>.yml` plus all transitive `kas/layers/*.yml` dependencies matching real Wrynose `LAYERDEPENDS`, and enables its single layer path:
     - `meta-yocto-bsp.yml` → `kas/repos/meta-yocto.yml`, enables `meta-yocto-bsp:`
     - `meta-oe.yml` → `kas/repos/meta-openembedded.yml`, enables `meta-oe:`
     - `meta-python.yml` → `kas/layers/meta-oe.yml`, enables `meta-python:`
     - `meta-networking.yml` → `kas/layers/meta-oe.yml` + `kas/layers/meta-python.yml`, enables `meta-networking:` (`LAYERDEPENDS_networking-layer = "core meta-python openembedded-layer"`)
     - `meta-filesystems.yml` → `kas/layers/meta-oe.yml` + `kas/layers/meta-networking.yml`, enables `meta-filesystems:` (`LAYERDEPENDS_filesystems-layer = "core openembedded-layer networking-layer"`)
     - `meta-raspberrypi.yml` → `kas/repos/meta-raspberrypi.yml`, enables `.:`
     - `meta-rauc.yml` → `kas/repos/meta-rauc.yml`, enables `.:`
     - `meta-virtualization.yml` → `kas/repos/meta-virtualization.yml` + `kas/layers/{meta-oe,meta-python,meta-networking,meta-filesystems}.yml`, enables `.:`
   - Overlapping inclusions deep-merge cleanly in KAS with zero duplicates or order fragility.
3. **`kas/base.yml`, `kas/machines/*.yml`, `kas/features/*.yml` (Composition Layer):**
   - `kas/base.yml` pins only `bitbake` (`2.18`, `layers: {}`) and `openembedded-core` (`wrynose`, `layers: { meta: }`), enables `yoctokit.layers: { meta-yoctokit: }`, sets `build_system: openembedded`, `distro: yoctokit`, `target: yoctokit-image-minimal`, `env: { YOCTOKIT_DEV: "0" }`, and `BB_DISKMON_DIRS` in `10-yoctokit-base`. It does **not** force `rm_work` (preserving `work/` for beginner & agent debugging; `rm_work` is documented as an opt-in disk-saving knob) and does **not** set `BB_GIT_SHALLOW` globally (avoiding breakage in recipes requiring git history).
   - `meta-yocto` (`meta-yocto-bsp`) is **not** forced into `base.yml`; it is only included by `kas/machines/genericx86-64.yml`.
   - **`local_conf_header` deterministic ordering:** Because KAS 5.5 emits `local_conf_header` entries in **alphabetical key order** (not YAML include order), YoctoKit enforces a numbered key convention:
     - `10-yoctokit-base` (`kas/base.yml`)
     - `20-yoctokit-machine-*` (`kas/machines/*.yml`)
     - `30-yoctokit-feature-*` (`kas/features/*.yml`)
     - `90-product` (recommended key prefix for customer `kas/product.yml` overrides, guaranteed to render after YoctoKit blocks in `local.conf`)
     - *Parse-order caveat:* `local_conf_header` controls ordering inside `local.conf` (which parses before `distro.conf`). Hard `=` assignments inside distro or feature `.inc` files still take precedence over `local.conf`. Among overridable upstream/machine defaults, YoctoKit restricts hard `=` strictly to the two variables that must override earlier layer/machine `?=` defaults (`CONTAINER_PROFILE` from `meta-virtualization/conf/layer.conf`, and `WKS_FILE` from machine `.conf`), backing both with customer-overridable `?=` knobs (`YOCTOKIT_CONTAINER_PROFILE`, `YOCTOKIT_RAUC_WKS`). All other overridable policy settings (`EFI_PROVIDER`, `QB_DRIVE_TYPE`, etc.) use `?=` directly so customers can override them in `local.conf`.
   - **Unified cache paths:** `yoctokit-kas.sh` sets `DL_DIR`, `SSTATE_DIR`, `BB_HASHSERVE_DB_DIR`, and `KAS_REPO_REF_DIR` under `${YOCTOKIT_CACHE_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/yoctokit}`. `kas/base.yml` avoids conflicting hardcoded cache paths so plain `kas` and `scripts/build.sh` behave predictably.

---

## 5. `meta-yoctokit` Layer & BitBake Design

### Layer Hygiene & `yocto-check-layer` Compliance
- `meta-yoctokit/README` (with maintainer info, patch submission instructions, and contact email, without referencing another README) and repository root `SECURITY.md` satisfy Wrynose `yocto-check-layer`'s `test_readme` and `test_security` checks.
- `meta-yoctokit/conf/layer.conf`:
  - `BBFILE_COLLECTIONS += "yoctokit"`
  - `BBFILE_PRIORITY_yoctokit = "6"`
  - `LAYERSERIES_COMPAT_yoctokit = "wrynose"`
  - `LAYERDEPENDS_yoctokit = "core"`
  - `addpylib ${LAYERDIR}/lib yoctokit` (registers `yoctokit.sanity` and `yoctokit.rauc_qa` cleanly as BitBake Python libraries; neither module imports `bb` at top level so Tier 0 host tests run without BitBake)
  - **No global `INHERIT` in `layer.conf`** and **zero `.bbappend` files outside `dynamic-layers/`** — merely adding `meta-yoctokit` to `bblayers.conf` never mutates task signatures of non-YoctoKit distros, keeping `yocto-check-layer` (`test_signatures`) completely clean.
  - `BBFILES_DYNAMIC` registers `raspberrypi`, `rauc`, and `virtualization-layer` subtrees under `meta-yoctokit/dynamic-layers/`.
- **Double-gating dynamic metadata & `PROVIDES`/`RPROVIDES` recipes:** Because `BBFILES_DYNAMIC` activates on layer *presence* (not feature selection):
  - Every `.bbappend` under `dynamic-layers/` gates its changes on `DISTRO_FEATURES` / `YOCTOKIT_FEATURES` using parse-time `:=` so disabled features produce zero task-signature mutations.
  - Every new recipe under `dynamic-layers/` that declares virtual `PROVIDES`/`RPROVIDES` or targets a specific profile (`yoctokit-rauc-grub-conf_1.0.bb` providing `virtual-grub-bootconf`, `yoctokit-update-bundle.bb`) raises `bb.parse.SkipRecipe(...)` unless its activating feature (`rauc-qemux86-64`) is enabled, avoiding "Multiple providers" noise and world-build failures when `meta-rauc` is present without the profile.
  - Verified in Tier 1 by running `yocto-check-layer` both standalone AND with `--additional-layers meta-rauc meta-virtualization` (plus `--dependency` for `meta-openembedded` sublayers) from a clean non-YoctoKit baseline!
- Reusable `.bbclass` files live under `meta-yoctokit/classes-recipe/` and `classes-global/`; opt-in `.wks.in` and GRUB boot config files live under `meta-yoctokit/files/wic/` (matching OE-Core's default `WKS_SEARCH_PATH`).

### Distro Foundation (`yoctokit-base.inc` & `yoctokit.conf`)
- **`conf/distro/include/yoctokit-base.inc`** builds directly on Wrynose OE-Core without duplicating or writing ineffective overrides for upstream `bitbake.conf` / `defaultsetup.conf` assignments:
  - **Preserved Wrynose OE-Core built-ins (never stripped or fought):**
    - `defaultsetup.conf`: `uninative`, `security_flags`, `no-static-libs`, `create-spdx` (SPDX 3.0 SBOMs enabled out of the box), `PACKAGE_CLASSES ?= "package_ipk"`, `INIT_MANAGER ??= "systemd"`, `glibc`.
    - `bitbake.conf` / `default-distrovars.inc`: `TMPDIR = "${TOPDIR}/tmp"` (`TCLIBCAPPEND` is retired in Wrynose via `BB_RENAMED_VARIABLES[TCLIBCAPPEND]` and must **never** be set), `BB_SIGNATURE_HANDLER = "OEEquivHash"`, `BB_HASHSERVE = "auto"`, `DISTRO_FEATURES_DEFAULTS`, and `qemu-system-native` `sdl slirp`.
    - Note: `TARGET_VENDOR`, `SDK_VENDOR`, and `MAINTAINER` are set with hard `=` in `bitbake.conf` before distro parsing (`?=` in a distro `.inc` has no effect, and stamping `MAINTAINER = "YoctoKit"` onto customer distros conflicts with customer ownership). Customers set their own vendor/maintainer identity in `meta-<product>/conf/distro/<product>.conf`; `conf/distro/yoctokit.conf` sets `TARGET_VENDOR = "-yoctokit"` and `SDK_VENDOR = "-yoctokitsdk"` explicitly for the starter distro only.
  - **Explicit YoctoKit foundation variables in `yoctokit-base.inc`:**
    - `YOCTOKIT_BASE_INCLUDED = "1"` (foundation marker allowing distro-agnostic checks without assuming `DISTRO == "yoctokit"`)
    - Build-directory-independent repository/keys anchoring (works identically in native mode, in `kas-container`, and with custom out-of-tree `--build-dir` paths where `${TOPDIR}/..` is not the customer repo root):
      ```bitbake
      # openembedded-core lives at <repo>/sources/openembedded-core in both native and kas-container (/work/sources/openembedded-core)
      YOCTOKIT_REPO_ROOT ?= "${@os.path.normpath(os.path.join(d.getVar('COREBASE'), '..', '..'))}"
      YOCTOKIT_KEYS_DIR ?= "${YOCTOKIT_REPO_ROOT}/keys"
      ```
    - Feature & scoped image composition defaults:
      - `YOCTOKIT_KNOWN_FEATURES ?= "dev ssh networking ro-rootfs containers cve weston rauc rauc-qemux86-64"`
      - `YOCTOKIT_FEATURES ??= ""` and `YOCTOKIT_FEATURES_LOADED ??= ""`
      - `YOCTOKIT_IMAGE_FEATURES ??= ""`, `YOCTOKIT_IMAGE_INSTALL ??= ""`, `YOCTOKIT_IMAGE_FSTYPES ??= ""`, `YOCTOKIT_IMAGE_EFI_BOOT_FILES ??= ""`
      - `YOCTOKIT_IMAGE_FSTYPES:append:qemuall = " ext4"` (applied only by `yoctokit-image.bbclass`, never leaking to initramfs!)
      - `YOCTOKIT_ALLOW_UNSAFE_PROD ??= "0"`
      - `YOCTOKIT_SSH_AUTHORIZED_KEYS ??= ""`
      - `QB_CMDLINE_IP_SLIRP ?= "yoctokit.net=networkd"` (a non-blank, harmless dotted kernel parameter that survives `ConfigParser` serialization in `.qemuboot.conf` without supplying `ip=`, so OE-Core `80-wired.network`'s `KernelCommandLine=!ip` guard allows `systemd-networkd` to genuinely acquire DHCP leases during QEMU boots!)
    - `INHERIT += "yoctokit-sanity"` (scoped to distros using `yoctokit-base.inc`, never global in `layer.conf`).
  - **Single custom build-tier override (`:yoctokit-dev`):**
    ```bitbake
    YOCTOKIT_DEV ??= "0"
    DISTROOVERRIDES:append = "${@':yoctokit-dev' if d.getVar('YOCTOKIT_DEV') == '1' else ''}"
    require ${@'conf/distro/include/features/dev.inc' if (d.getVar('YOCTOKIT_DEV') == '1' and not bb.utils.contains('YOCTOKIT_FEATURES_LOADED', 'dev', True, False, d)) else ''}
    ```
    All other features use standard Yocto mechanisms—never custom distro overrides. Dev mode is driven strictly at command invocation (`YOCTOKIT_DEV=1` via `--dev` or environment) rather than committed in KAS config files.
  - **Why `YOCTOKIT_FEATURES` complements Wrynose `OE_FRAGMENTS`:** Wrynose introduces `OE_FRAGMENTS` (evaluated via `addfragments` in `bitbake.conf` *after* `local.conf` and *before* `distro.conf`). `YOCTOKIT_FEATURES` provides one unified, parse-order-validated feature toggle that works identically whether enabled from KAS (`kas/features/<name>.yml`) or from a customer's `distro.conf`, while delegating under the hood to standard OE-Core/layer mechanisms (`IMAGE_FEATURES`, `IMAGE_CLASSES`, `DISTRO_FEATURES`, upstream `meta-virtualization` `CONTAINER_PROFILE`, etc.).
  - **Parse-order-safe feature loading without duplicate-include warnings:**
    - `kas/features/<name>.yml` adds `YOCTOKIT_FEATURES += "<name>"` inside its `30-yoctokit-feature-<name>` `local_conf_header` block (`local.conf` parses before `distro.conf`).
    - Customers enabling features in their own `distro.conf` set `YOCTOKIT_FEATURES += "<name>"` **before** `require conf/distro/include/yoctokit-base.inc` (using `+=`, never hard `=`), OR directly `require conf/distro/include/features/<name>.inc`.
    - `yoctokit-base.inc` dispatches each built-in feature in deterministic order (`rauc` before `rauc-qemux86-64`) using a double-include guard:
      ```bitbake
      require ${@'conf/distro/include/features/<name>.inc' if (bb.utils.contains('YOCTOKIT_FEATURES', '<name>', True, False, d) and not bb.utils.contains('YOCTOKIT_FEATURES_LOADED', '<name>', True, False, d)) else ''}
      ```
    - Every `features/<name>.inc` records `YOCTOKIT_FEATURES += "<name>"` and `YOCTOKIT_FEATURES_LOADED += "<name>"` (simple `+=`, never self-referencing `:append`). In addition, `rauc-qemux86-64.inc` guard-requires `features/rauc.inc` if `rauc` is not yet in `YOCTOKIT_FEATURES_LOADED`, so direct customer `require conf/distro/include/features/rauc-qemux86-64.inc` works identically to `kas/features/rauc-qemux86-64.yml`.
    - `yoctokit-sanity.bbclass` (running once per parse on `bb.event.ConfigParsed`) calls `yoctokit.sanity.validate_config(d)` and fails loudly (`bb.fatal`) on any violation:
      1. `YOCTOKIT_DEV` must be `"0"` or `"1"`.
      2. `"dev"` must **not** be committed in `YOCTOKIT_FEATURES` when `YOCTOKIT_DEV != "1"`, and when `YOCTOKIT_DEV == "1"`, `dev.inc` must have loaded cleanly (`"dev"` in `YOCTOKIT_FEATURES_LOADED`).
      3. Every token in `YOCTOKIT_FEATURES` must be in `YOCTOKIT_KNOWN_FEATURES` (extensible via `YOCTOKIT_KNOWN_FEATURES += "..."`).
      4. Every built-in token in `YOCTOKIT_FEATURES` must appear in `YOCTOKIT_FEATURES_LOADED` (catching any late `:append` or post-`require` assignment loudly).
      5. Every enabled feature requiring an optional layer collection (`rauc`, `virtualization-layer`) checks `BBFILE_COLLECTIONS` and emits an actionable error pointing to `kas/features/<name>.yml`.
      6. Container profile check: when `"containers"` in `YOCTOKIT_FEATURES`, `YOCTOKIT_CONTAINER_PROFILE` (and `CONTAINER_PROFILE`) must be in `{"podman", "docker"}`.
      7. RAUC profile/machine & prod-keyring checks:
         - `"rauc-qemux86-64"` requires `"rauc"` in `YOCTOKIT_FEATURES` and `MACHINE == "qemux86-64"`.
         - Enabling `"rauc"` without `"rauc-qemux86-64"` requires `YOCTOKIT_RAUC_CUSTOM_BOARD == "1"`.
         - When `"rauc"` is enabled in production (`YOCTOKIT_DEV != "1"`) and `YOCTOKIT_RAUC_KEYRING_MANAGED == "1"` (default), `YOCTOKIT_RAUC_KEYRING` must be set to an existing file (failing fast at parse time instead of letting `rauc-conf` fall back to meta-rauc's placeholder `ca.cert.pem`; customers managing `RAUC_KEYRING_FILE` directly via their own `rauc-conf.bbappend` set `YOCTOKIT_RAUC_KEYRING_MANAGED = "0"` to defer verification to `do_image_qa`). Note that `keys/` is gitignored, so public production keyrings should be committed in a tracked path inside the customer repository (e.g. `meta-<product>/files/`), keeping them versioned and visible inside `kas-container`. In dev (`YOCTOKIT_DEV == "1"`), emit a warning pointing to `./scripts/gen-dev-keys.sh` if the keyring file is not yet generated.
- **`conf/distro/yoctokit.conf`** is a thin starter distro wrapper setting `DISTRO`, `DISTRO_NAME`, `DISTRO_VERSION`, `TARGET_VENDOR = "-yoctokit"`, `SDK_VENDOR = "-yoctokitsdk"`, and `require conf/distro/include/yoctokit-base.inc`.

### Scoped Image Composition, Machine Hardware Packages & Prod Guardrails
- **No leaking image settings into initramfs:** Feature `.inc` files never mutate global `IMAGE_FEATURES`, `IMAGE_INSTALL`, `IMAGE_FSTYPES`, `WKS_FILE`, or `IMAGE_EFI_BOOT_FILES` directly; instead they append to `YOCTOKIT_IMAGE_FEATURES`, `YOCTOKIT_IMAGE_INSTALL`, `YOCTOKIT_IMAGE_FSTYPES`, and `YOCTOKIT_IMAGE_EFI_BOOT_FILES`, which are applied exclusively by `yoctokit-image.bbclass` (so initramfs and non-YoctoKit images are completely unaffected!).
- **Machine- & distro-aware lean base packagegroup (`packagegroup-yoctokit-base.bb`):**
  - Sets `PACKAGE_ARCH = "${MACHINE_ARCH}"`, `RDEPENDS:${PN} += "${MACHINE_EXTRA_RDEPENDS} ${DISTRO_EXTRA_RDEPENDS}"`, and `RRECOMMENDS:${PN} += "${MACHINE_EXTRA_RRECOMMENDS} ${DISTRO_EXTRA_RRECOMMENDS}"`.
  - Replacing `packagegroup-base-extended` therefore stays genuinely minimal without dropping machine-essential drivers/firmware (`kernel-modules` + `linux-firmware` on `genericx86-64`, `kernel-modules` + `udev-rules-rpi` + Wi-Fi/BT firmware on Raspberry Pi) or customer `DISTRO_EXTRA_*` hooks.
- **`classes-recipe/yoctokit-image.bbclass` & `yoctokit-image-minimal.bb`:**
  - Inherits `core-image` and `image-buildinfo` (`/etc/buildinfo`).
  - Overrides `CORE_IMAGE_BASE_INSTALL` *after* `inherit core-image` and applies scoped feature payloads via `:append` so customer images setting `IMAGE_INSTALL = "..."` never silently drop enabled features:
    ```bitbake
    inherit core-image image-buildinfo

    CORE_IMAGE_BASE_INSTALL = "\
        packagegroup-core-boot \
        packagegroup-yoctokit-base \
        ${CORE_IMAGE_EXTRA_INSTALL} \
    "
    IMAGE_INSTALL:append = " ${YOCTOKIT_IMAGE_INSTALL}"
    IMAGE_FEATURES:append = " ${YOCTOKIT_IMAGE_FEATURES}"
    IMAGE_FSTYPES:append = " ${YOCTOKIT_IMAGE_FSTYPES}"
    IMAGE_EFI_BOOT_FILES:append = " ${YOCTOKIT_IMAGE_EFI_BOOT_FILES}"
    IMAGE_LINK_NAME:append:yoctokit-dev = "-dev"
    ```
  - **Dev artifact `-dev` suffix:** Under `:yoctokit-dev`, `yoctokit-image.bbclass` appends `-dev` to `IMAGE_LINK_NAME` (producing `<image>-<machine>.rootfs-dev.ext4`, `<image>-<machine>.rootfs-dev.wic` without touching initramfs images!), and `yoctokit-rauc-bundle.bbclass` appends `-dev` to `BUNDLE_LINK_NAME` / `BUNDLE_NAME` (`<bundle>-<machine>-dev.raucb`) while automatically matching the `-dev` rootfs slot filename.
  - **Scoped RAUC WIC & GRUB checksum wiring:** When `"rauc-qemux86-64"` is in `YOCTOKIT_FEATURES`, `yoctokit-image.bbclass` (not distro-global config) applies:
    - `WKS_FILE = "${YOCTOKIT_RAUC_WKS}"` (intentional `=` overriding machine `?=` while remaining overridable via `YOCTOKIT_RAUC_WKS`)
    - `EXTRA_IMAGEDEPENDS:append = " ovmf"`
    - `do_image_wic[file-checksums] += "${@bb.utils.which(d.getVar('WKS_SEARCH_PATH'), 'yoctokit-rauc-grub.cfg') + ':True' if bb.utils.which(d.getVar('WKS_SEARCH_PATH'), 'yoctokit-rauc-grub.cfg') else ''}"` (ensuring edits to `yoctokit-rauc-grub.cfg` always invalidate and rebuild `do_image_wic`!).
  - **Signature-tracked root SSH `authorized_keys` hook (`ROOTFS_POSTPROCESS_COMMAND`):** When `ssh-server-openssh` is in `IMAGE_FEATURES`:
    - Reads `YOCTOKIT_SSH_AUTHORIZED_KEYS` (path inside the repo/container, e.g. `${YOCTOKIT_KEYS_DIR}/authorized_keys`; default `""`).
    - Registers conditional content hashing: `do_rootfs[file-checksums] += "${@'${YOCTOKIT_SSH_AUTHORIZED_KEYS}:True' if d.getVar('YOCTOKIT_SSH_AUTHORIZED_KEYS') else ''}"` and `yoctokit_install_ssh_authorized_keys[vardepsexclude] += "YOCTOKIT_SSH_AUTHORIZED_KEYS"` (so editing or revoking a key at the same path always invalidates `do_rootfs`, while relocating the checkout does not needlessly bust sstate).
    - When set, installs it to `${IMAGE_ROOTFS}${ROOT_HOME}/.ssh/authorized_keys` (`0600` inside `0700` dir, `0:0` ownership) and fails if the configured file does not exist.
    - When unset in a production build (`YOCTOKIT_DEV != "1"`), emits a clear `bb.warn` alerting the developer that key-based root SSH has no authorized keys provisioned.
  - **Fail-fast prod guardrail (parse-time `SkipRecipe`, not global `bb.fatal`):** In anonymous Python, calls `yoctokit.sanity.validate_image_prod_safety(d)`. When `YOCTOKIT_DEV != "1"` and `YOCTOKIT_ALLOW_UNSAFE_PROD != "1"`, raises `bb.parse.SkipRecipe(...)` if `IMAGE_FEATURES` contains `debug-tweaks`, `allow-empty-password`, `empty-root-password`, or `allow-root-login`.

---

## 6. v0.1 Machine & Feature Catalog

### Maintained Machines (`kas/machines/*.yml`)

Support tiers are tracked per **`machine × profile`** in `catalog.yaml`:
- **`verified`**: Tier 2 boot/update test passed at a recorded commit & date in `catalog.yaml`.
- **`reference`**: Maintained KAS fragment & config, parse-checked locally, not yet hardware-qualified.
- **`experimental`**: Early/community-guided integration, not release-qualified.

| KAS Fragment | `MACHINE` | Extra Layer | Initial Tier (Base Boot) |
|---|---|---|---|
| `kas/machines/qemuarm64.yml` | `qemuarm64` | *(none)* | Target `verified` (Tier 2 QEMU) |
| `kas/machines/qemux86-64.yml` | `qemux86-64` | *(none)* | Target `verified` (Tier 2 QEMU) |
| `kas/machines/genericx86-64.yml` | `genericx86-64` | `kas/layers/meta-yocto-bsp.yml` | `reference` |
| `kas/machines/raspberrypi4-64.yml` | `raspberrypi4-64` | `kas/layers/meta-raspberrypi.yml` | `reference` *(Wi-Fi firmware requires customer-approved `LICENSE_FLAGS_ACCEPTED += "synaptics-killswitch"`)* |
| `kas/machines/raspberrypi5.yml` | `raspberrypi5` | `kas/layers/meta-raspberrypi.yml` | `reference` *(Wi-Fi firmware requires customer-approved `LICENSE_FLAGS_ACCEPTED += "synaptics-killswitch"`)* |

Other vendor BSPs (NXP, TI, STM32, Rockchip, etc.) are added in the customer's repo following `docs/adding-a-bsp.md` and `skills/yoctokit-dev/SKILL.md`.

### Built-In Capabilities (No Feature Flag Required)
- **SPDX 3.0 SBOM:** Enabled by default via Wrynose OE-Core's `create-spdx` (`INHERIT_DISTRO`). Catalog documents tuning knobs (`SPDX_INCLUDE_SOURCES`, output paths, and how to disable for rapid local iteration).
- **Out-of-the-box wired DHCP:** Provided directly by Wrynose OE-Core's `systemd` (`networkd`/`resolved` enabled in default `PACKAGECONFIG`) and `systemd-conf` (`PACKAGECONFIG ??= "dhcp-ethernet"`, installing `80-wired.network` with `Type=ether`, `Name=!veth*`, `KernelCommandLine=!nfsroot`, `KernelCommandLine=!ip`, `DHCP=yes`, and `ClientIdentifier=mac`). YoctoKit preserves this upstream default without duplicating or shadowing it (and sets `QB_CMDLINE_IP_SLIRP ?= "yoctokit.net=networkd"` so QEMU SLIRP boots survive `.qemuboot.conf` parsing without injecting `ip=dhcp`, genuinely exercising `systemd-networkd`).

### Optional Features (`kas/features/*.yml` + `conf/distro/include/features/*.inc`)

*(Note: Development mode `dev` is intentionally **not** a committed `kas/features/*.yml` file; it is activated at command invocation via `./scripts/build.sh --dev` or `YOCTOKIT_DEV=1`, which builds in `build-dev/`, loads `conf/distro/include/features/dev.inc`, and adds `-dev` suffixes to image and bundle artifacts.)*

| Feature / Mode | Activation / KAS Layer Deps | BitBake Behavior & Key Customer Knobs |
|---|---|---|
| `dev` *(build mode)* | Command-time only (`--dev` or `YOCTOKIT_DEV=1`; no KAS file) | Forwarded via `kas/base.yml` `env: { YOCTOKIT_DEV: "0" }`. When `YOCTOKIT_DEV == "1"`, `yoctokit-base.inc` activates `:yoctokit-dev` and loads `features/dev.inc`: adds `packagegroup-yoctokit-dev` (OE-Core-only tools: `gdbserver`, `strace`, `less`, `procps`), `package-management` (skipped when `ro-rootfs` is active), Wrynose split dev SSH features (`allow-root-login`, `empty-root-password`, `allow-empty-password`), and `-dev` artifact suffixes in `build-dev/`. |
| `ssh` | *(none)* | Adds upstream `ssh-server-openssh` to `YOCTOKIT_IMAGE_FEATURES` + `packagegroup-yoctokit-ssh` (`openssh-sftp-server`). Relies on OE-Core OpenSSH's default `#PermitRootLogin prohibit-password` (key-based root auth) + `yoctokit-image.bbclass`'s signature-tracked `YOCTOKIT_SSH_AUTHORIZED_KEYS` hook in production; `:yoctokit-dev` enables open root SSH via upstream `rootfs-postcommands`. Zero `openssh_%.bbappend`. |
| `networking` | *(none — OE-Core only)* | Installs `packagegroup-yoctokit-networking` (`wpa-supplicant`, `iw`, `ethtool`, `curl`, `iproute2`, `yoctokit-wifi-defaults` installing `80-wlan.network` for `Name=wl*` DHCP) and documents `wpa_supplicant@wlan0` provisioning (`wifi` is already in OE-Core's `DISTRO_FEATURES_DEFAULTS`). Zero external layer dependencies. |
| `ro-rootfs` | *(none)* | Adds `read-only-rootfs` to `YOCTOKIT_IMAGE_FEATURES` (`volatile-binds` is already pulled by `systemd`), installs standalone `yoctokit-data-mount` (`YOCTOKIT_DATA_MOUNT ?= "/data"`, `YOCTOKIT_DATA_LABEL ?= "data"`), and implements the race-free `/data` persistence contract below without any core-recipe `.bbappend`s. |
| `containers` | `kas/layers/meta-virtualization.yml` *(→ `meta-oe`, `meta-python`, `meta-networking`, `meta-filesystems`)* | Adds `virtualization seccomp ipv6` to `DISTRO_FEATURES`, snapshots the prior profile with immediate expansion (`_YOCTOKIT_PREV_CONTAINER_PROFILE := "${CONTAINER_PROFILE}"`) before setting `YOCTOKIT_CONTAINER_PROFILE ?= "${@d.getVar('_YOCTOKIT_PREV_CONTAINER_PROFILE') if d.getVar('_YOCTOKIT_PREV_CONTAINER_PROFILE') not in (None, '', 'default') else 'podman'}"` and `CONTAINER_PROFILE = "${YOCTOKIT_CONTAINER_PROFILE}"` (breaking circular expansion while preserving any prior upstream `container-host-*.conf` choice and overriding `meta-virtualization/conf/layer.conf`'s `?= "default"` to `"podman"`). Relies on upstream `meta-virt-container-cfg` (`USER_CLASSES`) to include `meta-virt-container-${CONTAINER_PROFILE}.inc` once (zero duplicate-inclusion warnings), installs `packagegroup-yoctokit-containers` (with `REQUIRED_DISTRO_FEATURES = "virtualization seccomp ipv6"`, delegating to upstream `packagegroup-podman` + `packagegroup-netavark` or `packagegroup-docker` + `${VIRTUAL-RUNTIME_container_runtime}`), and uses `meta-virtualization`'s native `linux-yocto` kernel support plus a gated `linux-raspberrypi` `.cfg` adapter under `dynamic-layers/raspberrypi/`. |
| `cve` | *(none)* | Opt-in Wrynose SBOM vulnerability analysis aligned with OE-Core's `meta/conf/fragments/yocto/sbom-cve-check.conf` (`cve-check.bbclass` was removed in Wrynose): appends `sbom-cve-check` to `IMAGE_CLASSES`, sets `SPDX_INCLUDE_VEX ?= "all"`, `SPDX_INCLUDE_COMPILED_SOURCES:pn-linux-yocto ?= "1"`, `SPDX_INCLUDE_COMPILED_SOURCES:pn-linux-raspberrypi ?= "1"`, and `SRCREV:pn-sbom-cve-check-update-{nvd,cvelist}-native ?= "${AUTOREV}"` (overridable to pinned SHAs for offline/reproducible builds; documents `AUTOREV` parse-time network caveats and `do_sbom_cve_check` JSON/VEX outputs). |
| `weston` | *(none)* | Adds `DISTRO_FEATURES:append = " pam"` (required by Wrynose `packagegroup-core-weston.bb` when `systemd` is the init manager; clearly documented as a distro-wide change rebuilding `shadow`, `openssh`, and `systemd` with PAM) and uses OE-Core's upstream `weston` image feature (`YOCTOKIT_IMAGE_FEATURES += "weston"`), which installs `packagegroup-core-weston` and switches `SYSTEMD_DEFAULT_TARGET` to `graphical.target`. Adds no mandatory X11 packages/image features (customers opting out of X11 globally set `DISTRO_FEATURES_OPTED_OUT += "x11"`). |
| `rauc` | `kas/layers/meta-rauc.yml` | **Generic RAUC foundation:** adds `rauc` to `DISTRO_FEATURES` (which also activates upstream `meta-rauc`'s `linux-yocto` `rauc.cfg` automatically—no duplicate kernel `.bbappend`!), installs `packagegroup-yoctokit-rauc` (`rauc`, `rauc-mark-good`), activates `IMAGE_CLASSES:append = " rauc-config-qa"` (skips non-RAUC/initramfs images and validates every image that installs `rauc`), provides `yoctokit-rauc-bundle.bbclass` (wraps `bundle.bbclass`, adds `openssl-native` dep, appends `-dev` to `BUNDLE_LINK_NAME`/`BUNDLE_NAME` and resolves the matching `-dev` rootfs slot filename under `:yoctokit-dev`, adds `:True` `do_bundle[file-checksums]` entries for file-path `RAUC_CERT_FILE`/`RAUC_KEY_FILE` so key/cert rotation at the same path always re-runs `do_bundle` & QA, skips file-checksum/existence/local-PEM QA cleanly when `RAUC_KEY_FILE` or `RAUC_CERT_FILE` is a `pkcs11:` HSM URI, and checks every cert in file-based `RAUC_CERT_FILE` against `YoctoKit-UNOFFICIAL-DEV` in prod), wires `YOCTOKIT_RAUC_KEYRING` via **`meta-rauc`'s documented `FILESEXTRAPATHS` + basename `RAUC_KEYRING_FILE` pattern** (inside `rauc-conf.bbappend` only, guarded against empty `YOCTOKIT_RAUC_KEYRING`, leaving `RAUC_KEYRING_URI` at upstream default `file://${RAUC_KEYRING_FILE}` so BitBake unpacks directly to `${UNPACKDIR}/${RAUC_KEYRING_FILE}` and shares sstate across native/container builds; defaults to `${YOCTOKIT_KEYS_DIR}/dev-keyring.pem` ONLY under `:yoctokit-dev`), and fails fast at parse time in prod if `YOCTOKIT_RAUC_KEYRING_MANAGED == "1"` (default) and `YOCTOKIT_RAUC_KEYRING` is unset/missing, or if no profile/custom-board flag is set. |
| `rauc-qemux86-64` | Includes `kas/features/rauc.yml` | **Complete v0.1 reference A/B boot profile for `qemux86-64` (GRUB-EFI + OVMF):** guard-requires `rauc.inc` if directly required, validated to require `MACHINE == "qemux86-64"`, and self-contained with or without `ro-rootfs`. Sets `YOCTOKIT_RAUC_COMPATIBLE ?= "yoctokit-qemux86-64"`, `EFI_PROVIDER ?= "grub-efi"`, `QB_DRIVE_TYPE ?= "/dev/vd"` (both `?=` so customers can override in `local.conf`!), `PREFERRED_RPROVIDER_virtual-grub-bootconf ?= "yoctokit-rauc-grub-conf"`, `MACHINE_FEATURES:append = " efi"`, `YOCTOKIT_RAUC_WKS ?= "yoctokit-rauc-qemux86-64.wks.in"`, `YOCTOKIT_IMAGE_FSTYPES:append = " wic ext4"`, `YOCTOKIT_IMAGE_EFI_BOOT_FILES:append = " grubenv;EFI/BOOT/grubenv"` (all scoped to `yoctokit-image.bbclass`, never leaking to initramfs!), and installs `kernel-image kernel-modules`, `yoctokit-data-mount` (strict `/data`), `yoctokit-rauc-grub-conf` (`SkipRecipe`-gated unless `rauc-qemux86-64` enabled; ships `/boot/efi` dir + `boot-efi.mount` + `grubenv` + `rauc.service` drop-in), and `grub-editenv`. Gated `rauc-conf.bbappend` renders `system.conf.in` with `@RAUC_COMPATIBLE@` and `@RAUC_KEYRING_FILE@`, `grubenv=/boot/efi/EFI/BOOT/grubenv`, `statusfile=/data/rauc/rauc.status`, `/dev/vda2` (`A`), `/dev/vda3` (`B`). Includes concrete `yoctokit-update-bundle.bb` (`verity`, `SkipRecipe` unless `rauc-qemux86-64` active). |

### Read-Only Rootfs & RAUC (`/data` + `/boot/efi`) Persistence Contract
`ro-rootfs` never imposes a partition layout; instead `yoctokit-data-mount` implements a race-free, native-systemd mountpoint and boot-order contract (`YOCTOKIT_DATA_MOUNT ?= "/data"`, `YOCTOKIT_DATA_LABEL ?= "data"`):
- **Device-path `What=` & pre-created mountpoint directories (critical for systemd + `ro-rootfs`):**
  - Because systemd only attaches `.device` unit dependencies when `What=` is a `/dev/...` device path (`is_device_path()` in systemd `mount.c`, NOT `LABEL=...`), `data.mount` sets **`What=/dev/disk/by-label/${YOCTOKIT_DATA_LABEL}`** (default `/dev/disk/by-label/data`) and `boot-efi.mount` sets **`What=/dev/disk/by-label/efi`**.
  - Because systemd cannot `mkdir` mountpoints on a read-only rootfs, `yoctokit-data-mount` explicitly creates & packages `${YOCTOKIT_DATA_MOUNT}` (`/data`), and `yoctokit-rauc-grub-conf` explicitly creates & packages `/boot/efi`.
  - WKS layouts pass `--no-fstab-update` on every partition so wic never creates conflicting `/etc/fstab` entries.
- **Non-RAUC stateless-safe mode (`ro-rootfs` without `rauc`):**
  - `data.mount` uses `Options=nofail` (never `x-systemd.device-timeout=`, which systemd ignores inside native `.mount` files).
  - Installs a native systemd device drop-in `${systemd_system_unitdir}/dev-disk-by\x2dlabel-${ESCAPED_LABEL}.device.d/10-yoctokit-timeout.conf` with `[Unit] JobRunningTimeoutSec=30s` (matching `What=/dev/disk/by-label/...` so systemd actually enforces the 30-second timeout on missing disks while waiting cleanly for slow USB/SD devices and TCG udev).
  - `yoctokit-data-init.service` declares `Wants=data.mount` and `After=data.mount` (NOT `After=local-fs.target`), eliminating the `nofail` race so `yoctokit-data-init` always runs *after* `data.mount` either succeeds or hits its 30-second timeout.
- **Boot ordering & SSH host keys (zero `openssh_%.bbappend`):**
  - Installs `${systemd_system_unitdir}/sshdgenkeys.service.d/10-yoctokit-data.conf` declaring **both** `Wants=yoctokit-data-init.service` and `After=yoctokit-data-init.service` (ensuring socket-activated `sshd` always waits for `/data/ssh` setup on first connection).
  - **When `/data` is mounted (`mountpoint -q /data`):** `yoctokit-data-init.service` creates `/data/ssh` (`0700`) and `/data/rauc` (`0755`), and bind-mounts `/data/ssh` onto `/run/ssh` (`/var/run/ssh`) before `sshdgenkeys.service` runs. Because OE-Core's `read_only_rootfs_hook` configures `sshd_config_readonly` and `/etc/default/ssh` to use `/var/run/ssh`, OpenSSH automatically persists and reuses host keys on `/data/ssh`.
  - **When `/data` is absent:** `yoctokit-data-init.service` exits cleanly without bind-mounting, and OpenSSH generates ephemeral host keys in tmpfs `/var/run/ssh`.
- **RAUC strict persistence (`rauc` + `ro-rootfs`, or `rauc-qemux86-64` standalone):**
  - `data.mount` omits `nofail` (and omits the 5s non-fatal timeout drop-in), and `rauc.service.d/10-yoctokit-data.conf` declares `Requires=data.mount` + `After=data.mount yoctokit-data-init.service`, ensuring RAUC fails loudly if `/data/rauc` is unavailable.
  - In `rauc-qemux86-64`, `yoctokit-rauc-grub-conf` additionally installs `boot-efi.mount` (`What=/dev/disk/by-label/efi`, `Where=/boot/efi`, `Type=vfat`, `Options=rw,sync`, `WantedBy=local-fs.target`) and `rauc.service.d/10-yoctokit-grubenv.conf` (`Requires=boot-efi.mount`, `After=boot-efi.mount`) so BOTH Slot A and Slot B mount the shared writable ESP `/boot/efi/EFI/BOOT/grubenv` identically after A/B updates.
- **`/etc/machine-id` (honest v0.1 behavior):** Because systemd PID 1 initializes `/etc/machine-id` before mount units run, `/etc/machine-id` remains empty in the image (via OE-Core's `systemd_handle_machine_id`) and is **transient per boot** on a read-only rootfs in v0.1. Persistent `machine-id` requires an initramfs mount and is documented as a customer-optional extension in `docs/ro-rootfs.md`.

---

## 7. Starter Showcase Template & Thin Build Scripts

### Zero-Drift Thin Scripts
- **Customer repo `scripts/build.sh` (~35 lines):**
  - Pins `KAS_IMAGE_VERSION=5.5` (for Day-0 container consistency before `sources/yoctokit` exists).
  - Supports `--dev`, `--native` / `--container`, `--build-dir <DIR>`, `--dry-run`, and subcommands (`build | checkout | shell | dump | clean`).
  - Implements the thin §3 bootstrap & sync contract (`YOCTOKIT_DIR` direct dispatch, dirty-tree protection, read-only YAML-only `--dry-run`, idempotent `checkout` before `exec`ing `sources/yoctokit/scripts/yoctokit-kas.sh` on real runs).
  - Completely optional: raw `kas` / `kas-container` commands always work directly.

- **Core scripts in `YoctoKit/scripts/`:**
  - `yoctokit-kas.sh`: Unified launcher over native `kas` or `kas-container` (`KAS_IMAGE_VERSION=5.5`, selectable via `--native` / `--container` or `YOCTOKIT_RUNNER`; default: `container` if `kas-container` + Docker/Podman are present, else `native` if `kas` is installed).
    - Supported subcommands: `build | checkout | shell | dump | clean` (omits `menu`, which requires a Kconfig file).
    - Supports `--dev` (or command-time `YOCTOKIT_DEV=1`, setting `YOCTOKIT_DEV=1` and defaulting `KAS_BUILD_DIR` to `$PWD/build-dev`; default prod sets `YOCTOKIT_DEV=0` and `$PWD/build`), `--build-dir <DIR>` (honored cleanly when passed by `run-qemu.sh --build-dir`), and `--runtime-args <args>` forwarding in container mode.
    - Manages shared host caches (`${YOCTOKIT_CACHE_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/yoctokit}/{downloads,sstate-cache,hashserv,git-mirrors}`).
    - Keeps `sources/`, `build/`, and `build-dev/` per-checkout.
    - Runs relative-worktree preflight checks before container launch and forwards optional `YOCTOKIT_CA_BUNDLE`.
    - Supports `YOCTOKIT_DIR=/path/to/YoctoKit` local override (mounts `:ro` at `/yoctokit` in container mode, generates KAS-schema-valid `.yoctokit/local.yml` inside the customer repo so external `--build-dir` works with KAS's same-repo rule, rejects `overrides.repos.yoctokit.url`, hard-refused when `CI=true` or when container mount targets a git worktree pointer file).
    - `--dry-run` emits a stable, single-command shell line: `YOCTOKIT_DEV=<0|1> KAS_BUILD_DIR=... DL_DIR=... SSTATE_DIR=... BB_HASHSERVE_DB_DIR=... KAS_REPO_REF_DIR=... [KAS_IMAGE_VERSION=5.5] <kas|kas-container> [args...] <subcmd> <config>`.
  - `run-qemu.sh`: Launches `qemuarm64` / `qemux86-64` builds via `yoctokit-kas.sh [--build-dir DIR] shell -c "QB_SLIRP_OPT='...' runqemu ..."` (using BitBake's built `qemu-system-native` and `ovmf` so no host QEMU/OVMF install is required).
    - Explicit artifact policy: boots uncompressed `ext4` by default (produced via `YOCTOKIT_IMAGE_FSTYPES:append:qemuall = " ext4"`, avoiding Wrynose's `.zst requires snapshot` error on persistent reboot/data-disk tests), `wic ovmf` when `--ovmf` is passed, and supports optional `--snapshot` for ephemeral runs.
    - Clean SSH port forwarding via `QB_SLIRP_OPT` (never duplicating `-netdev` in `qemuparams`):
      - Native mode: `QB_SLIRP_OPT="-netdev user,id=net0,hostfwd=tcp:127.0.0.1:${SSH_PORT}-:22"`
      - Container mode: pre-checks that host `127.0.0.1:${SSH_PORT}` is free (failing fast instead of letting `runqemu` silently shift ports and break `-p` mapping!), sets `QB_SLIRP_OPT="-netdev user,id=net0,hostfwd=tcp::${SSH_PORT}-:22"`, and passes `--runtime-args "-p 127.0.0.1:${SSH_PORT}:${SSH_PORT}"` so the host reaches SSH on `127.0.0.1:${SSH_PORT}` cleanly while binding only loopback on the host.
    - KVM forwarding: when `/dev/kvm` is accessible (and host arch matches guest arch), passes **both** `--kvm` to `kas-container` AND `kvm` to `runqemu`.
    - Data disk helper: documents `truncate -s 64M data.img && mkfs.ext4 -L data data.img` (and supports `--data-disk <path>` attached via `qemuparams` as a second virtio drive).
    - Supports `--machine`, `--dev`, `--build-dir <DIR>` (forwarded to `yoctokit-kas.sh --build-dir`), `--image` (default `yoctokit-image-minimal`), `--ovmf`, `--snapshot`, `--data-disk <path>`, `--ssh-port <port>` (default `2222`), `--headless` (`nographic`, default), `--gui`, `--native`/`--container`, and `--dry-run`.
  - `gen-dev-keys.sh`: Generates gitignored throwaway RAUC signing keys (`dev-key.pem`, `dev-cert.pem`, `dev-keyring.pem`) stamped with `/CN=YoctoKit-UNOFFICIAL-DEV` so both image keyring QA and bundle signing QA block accidental production shipment.
  - `validate.sh`: Runs Tier 0 static checks (`--ci`, default for GitHub Actions), plus on-demand local `--parse` (Tier 1) and `--full` (Tier 2) modes.

### Starter Showcase Template (`examples/starter/`)
A minimal, copy-ready customer repo template inside the monorepo (used as human showcase and reference for `yoctokit-bootstrap`; **kept outside GitHub Actions CI**, validated locally via `tests/verify_starter_local.sh`):
- `kas/product.yml`: Uses canonical URL `https://github.com/kunmath/YoctoKit.git` on branch `main`. During development prior to tagging v0.1, pins the current base commit on `main`, and is updated to each tagged release commit as a **post-tag release step** (documented in `skills/yoctokit-update-pins/SKILL.md`, since a git commit cannot contain its own SHA; `tests/verify_starter_local.sh` always exercises `YOCTOKIT_DIR="$REPO_ROOT"` to test HEAD). Sets `distro: starter` and `target: starter-image`, includes `base.yml` + `machines/qemuarm64.yml` + `features/ssh.yml`, self-references `meta-starter`.
- **Day-1 discoverable & agent-accessible login story:** Boots with OE-Core's `systemd-networkd` DHCP enabled automatically; production `starter` supports key-based root SSH (`YOCTOKIT_SSH_AUTHORIZED_KEYS`), while `./scripts/build.sh --dev build` (or `YOCTOKIT_DEV=1`) produces a `build-dev/` image (`starter-image-qemuarm64.rootfs-dev.ext4`) with open root SSH so developers and coding agents can immediately connect over the network to bring up and configure hardware without modifying `kas/product.yml`.
- `meta-starter/`:
  - `conf/layer.conf` (`LAYERDEPENDS_starter = "core yoctokit"`)
  - `conf/distro/starter.conf` (`require conf/distro/include/yoctokit-base.inc`, `DISTRO_NAME`, `DISTRO_VERSION`)
  - `recipes-core/images/starter-image.bb` (`inherit yoctokit-image`, installs `hello-starter`)
  - `recipes-apps/hello-starter/` (minimal example app + systemd unit setting `S = "${UNPACKDIR}"` for Wrynose)
- `scripts/build.sh` (~35-line thin shim) and `AGENTS.md` (explicitly naming gitignored `sources/yoctokit/catalog.yaml` and `sources/yoctokit/skills/` and forbidding edits under `sources/`).

---

## 8. Agent Workflow, `catalog.yaml` & Skills

### Structured `catalog.yaml`
Lives at `YoctoKit/catalog.yaml` and is mechanically cross-checked against `kas/` by `scripts/validate.sh`:
- Baseline metadata (`yocto_release: wrynose`, `bitbake_branch: "2.18"`, `kas_image_version: "5.5"`, `kas_schema: 23`, `series_branch: main`, `canonical_url: "https://github.com/kunmath/YoctoKit.git"`).
- `machines`: id, KAS file path, `MACHINE`, extra layers, `qemu_boot`, optional license-flag notes (e.g. RPi `synaptics-killswitch`), and per-profile support tier (`verified` with tested commit/date, `reference`, or `experimental`).
- `layers`: id, KAS file path, upstream repo, and `layer_deps` matching upstream `LAYERDEPENDS` (mechanically verified against each `kas/layers/<layer>.yml`'s transitive include closure).
- `features`: id, KAS file path, BitBake token, layer dependencies, overridable knobs, conflicts (e.g. `ro-rootfs` + `package-management`), distro-wide side effects (e.g. `weston` adding `pam`), persistent-storage requirements, and composition notes.
- Built-in capabilities & resource expectations (SPDX 3.0 default, OE-Core `systemd-conf` DHCP default, disk/time expectations).

### Two-Tier Skills (`skills/`, Open `SKILL.md` Standard)
1. **Installable Day-0 Bootstrap Skill (`skills/yoctokit-bootstrap/SKILL.md`):**
   - Installed once in the developer's coding agent (OpenCode, Claude Code, Codex, Cursor).
   - Interviews the developer (target board, product name, initial features, SSH key / dev-bringup setup, runner preference), scaffolds the customer repo (`kas/product.yml`, `meta-<product>/` with custom distro from Day 1, thin `scripts/build.sh`, `.gitignore`, `AGENTS.md`), runs initial `kas checkout`, and hands off to `sources/yoctokit/`.
2. **Version-Matched In-Repo Skills (read directly from `sources/yoctokit/skills/`):**
   - `yoctokit-dev/SKILL.md`: Read `sources/yoctokit/catalog.yaml` directly (since `sources/` is gitignored); never edit files under `sources/`; toggle features cleanly; add customer recipes (Wrynose `S = "${UNPACKDIR}"` conventions) or vendor BSP layers; use `90-product` `local_conf_header` keys (understanding `local.conf` vs distro `=` precedence); diagnose BitBake failures (`bitbake -e`, `log.do_*`, `oe-pkgdata-util`); require explicit human confirmation before flashing disks, overwriting signing keys, deleting caches, accepting commercial licenses (including RPi `synaptics-killswitch`), or changing prod security/update policy.
   - `yoctokit-update-pins/SKILL.md`: Safe workflow for updating `kas/repos/*.yml` or customer `repos.yoctokit.commit` (plus the post-tag release step updating `examples/starter/kas/product.yml`) with fast-forward ancestry checks and local parse validation before committing.
   - `yoctokit-qemu-test/SKILL.md`: Repeatable QEMU boot (including creating `mkfs.ext4 -L data` test disks), real `systemd-networkd` DHCP (`networkctl status`) + SSH smoke check, persistent `/data` reboot & missing-disk 30s timeout fallback test, and RAUC A/B qualification checklist (slot ID, `/boot/efi/EFI/BOOT/grubenv` access, bundle install/reboot/`rauc-mark-good`, failed-boot fallback, untrusted-bundle rejection, and `grubenv` slot-state persistence across cold reboot).

---

## 9. Verification & Fast GitHub Actions CI Strategy

Because there is no dedicated self-hosted build runner, **GitHub Actions CI runs only fast Tier 0 static checks (~1–3 minutes on `ubuntu-latest`)**, while BitBake parse, layer compliance, and QEMU runtime qualification run locally as release gates.

### Tier 0 — GitHub Actions CI (`scripts/validate.sh --ci`, ~1–3 min)
Runs on every push and pull request in `.github/workflows/ci.yml` (strictly excluding `examples/starter/`):
1. **Offline KAS schema & composition matrix:** Runs:
   ```sh
   kas dump --skip finish_setup_repos --skip repos_checkout --format json \
     kas/base.yml:kas/machines/<m>.yml[:kas/features/<f>.yml...]
   ```
   across all 5 machines × valid feature combinations (base, `ssh + networking + cve`, `containers + networking`, `weston`, `ro-rootfs + ssh`, plus `qemux86-64` × `rauc-qemux86-64 + ro-rootfs` and standalone `qemux86-64` × `rauc-qemux86-64`), verifying resolved repo pins, `env.YOCTOKIT_DEV == "0"`, zero layers produced by `kas.repos.Repo.factory` for `layers: {}` repos, complete transitive layer closures, alphabetical `local_conf_header` ordering, and real KAS 5.5 schema validation of generated `.yoctokit/local.yml` overlays (including with an external `--build-dir`). Explicitly labeled as offline composition validation (does not clone upstream repos).
2. **`catalog.yaml`, pin, helper & layer hygiene:** Verifies 1:1 correspondence between `catalog.yaml` and `kas/{machines,layers,features}/*.yml`, verifies `kas/layers/*.yml` transitive closures cover upstream `LAYERDEPENDS`, verifies every `kas/repos/*.yml` pins a 40-char commit SHA with exact `layers: {}`, verifies `meta-yoctokit/conf/layer.conf` targets `wrynose` with `addpylib` and no global `INHERIT`, verifies `meta-yoctokit/README` and root `SECURITY.md` satisfy `yocto-check-layer` requirements, verifies zero `.bbappend`s outside `dynamic-layers/`, verifies RAUC `FILESEXTRAPATHS` + basename keyring unpack contract and `:True` bundle signing checksums, verifies `/dev/disk/by-label/...` mount `What=` and packaged mountpoint dirs, runs unit tests on `yoctokit.sanity` and `yoctokit.rauc_qa` (including multi-cert PEM bundles with real `openssl` certs), and validates YAML syntax.
3. **Shell static analysis & host unit tests:** `shellcheck` on `scripts/*.sh`, plus host tests in `tests/test_scripts.sh` covering `yoctokit-kas.sh --dry-run` and `--build-dir`, `CI=true` refusal of `YOCTOKIT_DIR`, worktree refusal, `overrides.repos.yoctokit.url` rejection, real `kas dump` schema validation of `.yoctokit/local.yml` (including with external `--build-dir`), `build/` vs `build-dev/` selection, cache path defaults, `run-qemu.sh --dry-run` (ext4 default, `QB_SLIRP_OPT`, container `-p 127.0.0.1:<port>:<port>`, busy-port check, `--kvm` + `kvm`, `--ovmf`, `--data-disk`, `--build-dir`), and `gen-dev-keys.sh` `UNOFFICIAL-DEV` CN stamping.

### Tier 1 — Local BitBake Parse & Layer Compliance (`scripts/validate.sh --parse`, on-demand / release gate)
Run on a developer workstation before pin bumps or releases (using a temporary non-`UNOFFICIAL` test CA fixture `CN=YoctoKit-Tier1-Test-CA` for prod RAUC parse checks and throwaway dev keys for dev checks):
- `bitbake -p` and `bitbake -g` dependency-graph parse checks across maintained machines and feature sets—explicitly including `weston`, `containers`, `cve`, and `rauc-qemux86-64` both standalone (prod with test CA fixture, without `ro-rootfs`) and combined with `ro-rootfs` + `dev`.
- `bitbake -e` assertions confirming:
  - Evaluated `IMAGE_INSTALL` contains `packagegroup-core-boot`, `packagegroup-yoctokit-base` (with `MACHINE_EXTRA_*` and `DISTRO_EXTRA_*`), and enabled feature packagegroups (and omits `packagegroup-base-extended`).
  - Evaluated `CONTAINER_PROFILE` under `containers` resolves to `"podman"` by default (with `packagegroup-podman` / `packagegroup-netavark`), preserves a pre-set `"docker"` profile, and honors an explicit `YOCTOKIT_CONTAINER_PROFILE`.
  - Evaluated `QB_DRIVE_TYPE == "/dev/vd"`, `EFI_PROVIDER == "grub-efi"`, and `bitbake rauc-conf` install check verifying `/usr/lib/rauc/system.conf` and `/usr/lib/rauc/<keyring-basename>` are installed cleanly via `FILESEXTRAPATHS`.
- `yocto-check-layer` against `meta-yoctokit` (starting from a clean non-YoctoKit baseline build dir where `DISTRO != "yoctokit"` and `meta-yoctokit` is absent from initial `BBLAYERS`):
  1. Standalone pass against OE-Core (`test_readme`, `test_security`, `test_signatures`, `test_world`).
  2. Dynamic-layer pass with `--additional-layers <meta-rauc> <meta-virtualization>` and `--dependency <meta-openembedded sublayers>`, asserting `BBFILE_COLLECTIONS` actually contains `rauc` and `virtualization-layer` during the pass and proving `BBFILES_DYNAMIC` + `SkipRecipe` produce zero signature leakage or multiple-provider warnings when YoctoKit features are disabled.
- Negative parse-time sanity tests (asserting specific error messages, not just non-zero exit) confirming BitBake rejects unsafe `IMAGE_FEATURES` (`SkipRecipe`), invalid `YOCTOKIT_DEV` values or committed `YOCTOKIT_FEATURES += "dev"` when `YOCTOKIT_DEV != "1"`, late `YOCTOKIT_FEATURES`, `rauc-qemux86-64` on non-`qemux86-64` machines, and `rauc` in prod with unset/missing `YOCTOKIT_RAUC_KEYRING` at `ConfigParsed`.

### Tier 2 — Local End-to-End Build & QEMU Qualification (`scripts/validate.sh --full`, on-demand / release gate)
- **`qemuarm64` (`ssh` + `ro-rootfs`, prod with `YOCTOKIT_SSH_AUTHORIZED_KEYS` + `--dev`):** Build `yoctokit-image-minimal`, verify editing `authorized_keys` contents at the same path triggers `do_rootfs` rebuild, and boot headless via `scripts/run-qemu.sh` (including container-mode host SSH on `127.0.0.1:2222`), asserting systemd boot, real `systemd-networkd` DHCP (`/proc/cmdline` has no `ip=`, and `networkctl status <iface>` shows `Network File: .../80-wired.network`, setup state `configured`, and a DHCP lease), SSH login, persistent `/data/ssh` host-key reuse across reboot with a `mkfs.ext4 -L data` `--data-disk`, and clean 30-second timeout stateless fallback without `--data-disk`.
- **`qemux86-64` base:** Build `yoctokit-image-minimal` and boot headless via `scripts/run-qemu.sh`, asserting systemd boot and `systemd-networkd` DHCP (`/proc/cmdline` has no `ip=`, `80-wired.network` `configured`).
- **`qemux86-64` + `rauc-qemux86-64` + `ro-rootfs` + `dev`:** Build `yoctokit-image-minimal` + `yoctokit-update-bundle` and run (operating on a scratch copy of the deployed `.wic` so deployed build artifacts are never mutated in place!):
  1. Full `yoctokit-qemu-test` A/B qualification checklist (confirming `/dev/vda{1,2,3,4}` layout, writable `/boot/efi/EFI/BOOT/grubenv` in both slots, bundle install/reboot/`rauc-mark-good`, failed-boot fallback, untrusted-bundle rejection, `grubenv` persistence across cold reboot).
  2. Incremental checksum regression tests: (a) edit only `yoctokit-rauc-grub.cfg`, rebuild, and verify the updated `grub.cfg` inside the `.wic` ESP; (b) replace bundle signing key/cert at the same paths, rebuild `yoctokit-update-bundle`, and confirm `do_bundle` reruns and signs with the rotated cert.
  3. Separate production negative QA tests with explicit key fixtures (asserting exact failing task + error message): (a) prod image build with explicit `YOCTOKIT_RAUC_KEYRING` pointing to `YoctoKit-UNOFFICIAL-DEV` fails specifically in `do_image_qa`; (b) prod bundle build with valid test CA keyring + explicit `RAUC_KEY_FILE`/`RAUC_CERT_FILE` pointing to `YoctoKit-UNOFFICIAL-DEV` fails specifically in `do_bundle`.
- Run `tests/verify_starter_local.sh` against `examples/starter/` (including stale-checkout + changed-lockfile `--dry-run` non-mutation check).
- Record `support_tier: verified` in `catalog.yaml` **strictly** for the exact machine × profile combinations exercised above.
