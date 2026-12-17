---
name: yoctokit-bootstrap
description: Day-0 setup of a new YoctoKit-based Yocto (Wrynose) product repository. Interviews the developer, scaffolds a kas customer repo with a custom distro and product layer, runs the first kas checkout, and hands off to the version-matched skills in sources/yoctokit/.
---

# YoctoKit Bootstrap (Day 0)

Use this skill once, when a developer wants to start a new embedded Linux
product on YoctoKit. The reference result is the `examples/starter/` template in
the YoctoKit repository (`https://github.com/kunmath/YoctoKit.git`, branch
`main`). After bootstrap, stop using this skill and switch to the skills
shipped inside the pinned checkout (`sources/yoctokit/skills/`).

## 1. Interview

Ask the developer, and record the answers before writing any file:

1. **Product name** – lowercase identifier used for `meta-<product>`, the distro
   name, and `<product>-image`.
2. **Target machine** – one of the `machines:` in YoctoKit `catalog.yaml`
   (`qemuarm64`, `qemux86-64`, `genericx86-64`, `raspberrypi4-64`,
   `raspberrypi5`) or a vendor BSP (after the first checkout, hand off to
   `sources/yoctokit/skills/yoctokit-add-bsp/SKILL.md`).
   Raspberry Pi machines need `synaptics-killswitch` license acceptance: ask
   for explicit human approval before adding it.
3. **Initial features** – from `features:` in `catalog.yaml` (`ssh`,
   `networking`, `ro-rootfs`, `containers`, `cve`, `weston`, `rauc`,
   `rauc-qemux86-64`). Keep the first build small; `ssh` is recommended.
4. **SSH key / dev-bringup setup** – path to the public key for production
   key-based root login (`YOCTOKIT_SSH_AUTHORIZED_KEYS`), and whether the
   developer will use `--dev` images (open root SSH, `build-dev/`) for bringup.
5. **Runner preference** – `kas-container` (default; needs Docker/Podman plus `kas-container` 5.5 from `pip install kas==5.5` or the distro package)
   or native `kas` (`--native`).

## 2. Scaffold the customer repository

Create this layout (mirroring `examples/starter/`):

```text
<product>/
├── .gitignore          # build/ build-dev/ sources/ keys/ .yoctokit/
├── AGENTS.md           # agent rules for this product repo
├── kas/product.yml     # the single kas entry point
├── meta-<product>/
│   ├── conf/layer.conf                     # LAYERDEPENDS = "core yoctokit"
│   ├── conf/distro/<product>.conf          # custom distro from Day 1
│   └── recipes-core/images/<product>-image.bb
└── scripts/build.sh    # thin shim copied from examples/starter/scripts/build.sh
```

### `kas/product.yml`

The YoctoKit repo key **must** be named `yoctokit` (the helper scripts and
overlays address `repos.yoctokit`). Pin a full 40-character commit.

```yaml
header:
  version: 23
  includes:
    - repo: yoctokit
      file: kas/base.yml
    - repo: yoctokit
      file: kas/machines/qemuarm64.yml
    - repo: yoctokit
      file: kas/features/ssh.yml

distro: <product>
target: <product>-image

repos:
  yoctokit:
    url: https://github.com/kunmath/YoctoKit.git
    branch: main
    commit: <40-char commit from the YoctoKit main branch or release tag>
    path: sources/yoctokit
    layers:
      meta-yoctokit:
  <product>:
    layers:
      meta-<product>:

local_conf_header:
  90-product: |
    YOCTOKIT_SSH_AUTHORIZED_KEYS = "${YOCTOKIT_KEYS_DIR}/authorized_keys"
```

Product overrides always go under `local_conf_header` keys starting with
`90-product` so they render after YoctoKit's `10-`/`20-`/`30-` blocks.

### Custom distro from Day 1

Never ship the generic `yoctokit` distro. Create
`meta-<product>/conf/distro/<product>.conf`:

```bitbake
require conf/distro/include/yoctokit-base.inc

DISTRO = "<product>"
DISTRO_NAME = "<Product>"
DISTRO_VERSION = "1.0"
```

Distro-level features may be added with `YOCTOKIT_FEATURES += "<name>"`
**before** the `require` line; kas feature files are preferred.

### Image recipe

```bitbake
SUMMARY = "<Product> image"
LICENSE = "MIT"
inherit yoctokit-image
```

### Networking and SSH bringup

- DHCP is built in: OE-Core `systemd-conf` ships `80-wired.network`, and QEMU
  boots pass `QB_CMDLINE_IP_SLIRP` so no static `ip=` is set. Do not add a
  custom `.network` file unless the product needs one.
- Production images allow key-based root SSH only. Copy the developer's public
  key to `keys/authorized_keys` (gitignored) and point
  `YOCTOKIT_SSH_AUTHORIZED_KEYS` at it.
- For hardware bringup, `./scripts/build.sh --dev build` (or `YOCTOKIT_DEV=1`)
  builds a `-dev` image in `build-dev/` with open root SSH. Never commit
  `YOCTOKIT_DEV` or `YOCTOKIT_FEATURES += "dev"` into `kas/product.yml`.

### `AGENTS.md`

Copy `examples/starter/AGENTS.md` and replace `meta-starter` with
`meta-<product>`. It must name `sources/yoctokit/catalog.yaml` and
`sources/yoctokit/skills/`, and forbid editing anything under `sources/`.

## 3. Initial checkout

```bash
git init && git add . && git commit -m "Initial <product> scaffold"
./scripts/build.sh checkout        # or: kas checkout kas/product.yml
./scripts/build.sh --dry-run build # prints the exact kas command, no side effects
```

`kas checkout` clones YoctoKit into `sources/yoctokit/` at the pinned commit
plus every pinned upstream layer. Confirm `sources/yoctokit/catalog.yaml`
exists. A first cold build needs about 90 GB of disk and 1-4 hours; ask before
starting it.

## 4. Handoff

From now on, read the version-matched files inside the checkout:

- `sources/yoctokit/catalog.yaml` – machines, features, knobs, conflicts.
- `sources/yoctokit/skills/yoctokit-dev/SKILL.md` – daily development.
- `sources/yoctokit/skills/yoctokit-qemu-test/SKILL.md` – QEMU verification.
- `sources/yoctokit/skills/yoctokit-update-pins/SKILL.md` – bumping the pin.
- `sources/yoctokit/skills/yoctokit-add-bsp/SKILL.md` – adding a vendor BSP
  when the board is not in `catalog.yaml`.

These match the pinned YoctoKit commit exactly; this Day-0 skill may be older
or newer than the pinned release.
