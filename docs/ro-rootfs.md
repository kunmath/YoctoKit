# Read-Only Root Filesystem

The `ro-rootfs` feature (`kas/features/ro-rootfs.yml`) mounts `/` read-only and
redirects writable state to a persistent `/data` partition provided by the
`yoctokit-data-mount` recipe. It never imposes a partition layout: you create
the partition (in your WKS or at provisioning time).

## Knobs

| Variable | Default | Meaning |
| --- | --- | --- |
| `YOCTOKIT_DATA_MOUNT` | `/data` | Mountpoint (pre-created in the image). |
| `YOCTOKIT_DATA_LABEL` | `data` | Filesystem label of the data partition. |

The mount unit uses `What=/dev/disk/by-label/${YOCTOKIT_DATA_LABEL}` (a device
path, so systemd tracks the `.device` unit), for example
`What=/dev/disk/by-label/data`. Create the partition with a matching label:
`mkfs.ext4 -L data /dev/<partition>`.

## Missing disk behavior

- **Without RAUC (stateless-safe):** the mount uses `nofail`, and a native
  device drop-in sets `JobRunningTimeoutSec=30s`. If the disk is missing, boot
  continues after 30 seconds without `/data`.
- **With RAUC (strict):** `/data` is required. There is no `nofail` and no 30s
  drop-in; `rauc.service` requires the mount so updates fail loudly instead of
  losing slot status (`/data/rauc`).

## SSH host keys

`yoctokit-data-init.service` runs after the data mount. When `/data` is
mounted it creates `/data/ssh` (`0700`) and `/data/rauc`, and bind-mounts
`/data/ssh` onto `/run/ssh`, where OE-Core's read-only rootfs SSH setup keeps
host keys. Keys therefore persist across reboots. Without `/data`, OpenSSH
generates ephemeral host keys in tmpfs.

## `/etc/machine-id` (v0.1 limitation)

systemd initializes `/etc/machine-id` before any mount unit runs, so it cannot
come from `/data`. In v0.1 the image ships an empty `/etc/machine-id` and the ID
is **transient per boot**. If you need a stable ID, add an initramfs that mounts
the data partition and bind-mounts a persisted `machine-id` before switching
root; this is an optional customer extension.

## Other notes

- `package-management` is omitted in dev mode when `ro-rootfs` is enabled.
- Store container storage and application state under `/data`.
- Test the behavior in QEMU with
  [skills/yoctokit-qemu-test/SKILL.md](../skills/yoctokit-qemu-test/SKILL.md).
