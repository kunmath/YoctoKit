# YoctoKit

YoctoKit is a small, opinionated starting point for building embedded Linux
products with [Yocto Project](https://www.yoctoproject.org/) **Wrynose** and
[kas](https://kas.readthedocs.io/) 5.5, designed to be easy for both people and
coding agents.

It provides:

- composable kas files for machines and features (`kas/`),
- the `meta-yoctokit` layer with a hardened base distro include, image class,
  and feature recipes,
- thin helper scripts for builds, QEMU, dev keys, and validation,
- agent skills and a machine-readable [catalog.yaml](catalog.yaml).

## Quickstart

**With a coding agent:** install
[skills/yoctokit-bootstrap/SKILL.md](skills/yoctokit-bootstrap/SKILL.md) and
ask it to create a new product. It interviews you and scaffolds a repo like
the template below.

**By hand:** copy `examples/starter/` into a new git
repository, rename `meta-starter`, then:

```bash
./scripts/build.sh build          # production image in build/
./scripts/build.sh --dev build    # development image in build-dev/ (open root SSH)
./sources/yoctokit/scripts/run-qemu.sh --image starter-image --dev
ssh -p 2222 root@127.0.0.1
```

By default you need Docker or Podman, `git`, `bash`, and `kas-container` 5.5
(`pip install kas==5.5` or your distro's kas package).
A first build needs about 90 GB of disk, 16 GB of RAM, and 1-4 hours.

## Production vs development builds

| | Production (default) | Development (`--dev` or `YOCTOKIT_DEV=1`) |
| --- | --- | --- |
| Build dir | `build/` | `build-dev/` |
| SSH | key-based root login only | open root login |
| RAUC keys | your CA, required | `scripts/gen-dev-keys.sh` UNOFFICIAL keys |
| Artifact names | standard | `-dev` suffix |

Dev mode is selected at command time and is never committed.

## Machines and features

Machines: `qemuarm64`, `qemux86-64`, `genericx86-64`, `raspberrypi4-64`,
`raspberrypi5`. Features: `ssh`, `networking`, `ro-rootfs`, `containers`,
`cve`, `weston`, `rauc`, `rauc-qemux86-64`. DHCP and SPDX SBOMs are built in.
See [catalog.yaml](catalog.yaml) for kas files, knobs, conflicts, and support
tiers.

## Documentation

- [docs/architecture-design.md](docs/architecture-design.md) – design
- [docs/adding-a-bsp.md](docs/adding-a-bsp.md) – vendor BSPs
- [docs/rauc-updates.md](docs/rauc-updates.md) – A/B updates and keys
- [docs/ro-rootfs.md](docs/ro-rootfs.md) – read-only rootfs and `/data`
- [skills/](skills/) – agent skills (bootstrap, dev, update-pins, qemu-test,
  add-bsp)
- [AGENTS.md](AGENTS.md) – maintainer rules
- [SECURITY.md](SECURITY.md) – reporting vulnerabilities

## Verification tiers

- **Tier 0** (`./scripts/validate.sh --ci`, GitHub Actions): kas composition,
  catalog truthfulness, security gates, script tests, shellcheck.
- **Tier 1** (`--parse`, GitHub Actions & local): BitBake parse, `bitbake -e`
  assertions, `yocto-check-layer`, negative sanity checks.
- **Tier 2** (`--full`, local): image builds, QEMU boot, RAUC A/B
  qualification, starter verification.

## No lock-in

Customer repos are plain kas projects and `meta-yoctokit` is a standard
BitBake layer. `kas build kas/product.yml` works without any YoctoKit script,
and you can vendor `meta-yoctokit` and the `kas/repos/*.yml` pins at any time.
