# Starter Product

A minimal YoctoKit-based product for `qemuarm64`: OE-Core DHCP networking, SSH,
and a `hello-starter` systemd service.

## Build

```bash
./scripts/build.sh build          # production image in build/
./scripts/build.sh --dev build    # development image in build-dev/ (open root SSH)
```

`scripts/build.sh` checks out the YoctoKit commit pinned in `kas/product.yml`
into `sources/yoctokit/` and runs its helper. Use `--dry-run` to see the
commands without fetching or building; it needs only `bash`, `git` and `awk` on the host.

To build against a local, unpublished YoctoKit checkout (for example before
v0.1 is tagged), set `YOCTOKIT_DIR=/path/to/YoctoKit`; `scripts/build.sh` then
uses that checkout instead of fetching the pinned commit.

## SSH keys

Production images accept key-based root login only. Put your public key where
the YoctoKit SSH feature expects it (see `sources/yoctokit/skills/`), for
example generated with `sources/yoctokit/scripts/gen-dev-keys.sh`. Development
images allow open root SSH.

## Run in QEMU

```bash
./sources/yoctokit/scripts/run-qemu.sh --image starter-image --dev
```

## No lock-in

This is a plain kas project. `kas build kas/product.yml` works without any
YoctoKit scripts, and `meta-starter` is a standard BitBake layer.
