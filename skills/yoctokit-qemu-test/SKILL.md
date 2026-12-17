---
name: yoctokit-qemu-test
description: Repeatable QEMU verification of YoctoKit images - boot, systemd-networkd DHCP, SSH, persistent /data with ro-rootfs, and the full RAUC A/B qualification checklists for qemux86-64 (GRUB) and qemuarm64 (U-Boot).
---

# YoctoKit QEMU Testing

All commands use `scripts/run-qemu.sh` (in a customer repo:
`sources/yoctokit/scripts/run-qemu.sh`). It runs BitBake's own
`qemu-system-native` and `ovmf`, so no host QEMU is needed.

```text
run-qemu.sh [--machine qemuarm64|qemux86-64] [--dev] [--build-dir DIR]
            [--image NAME] [--ovmf|--wic] [--snapshot] [--data-disk FILE]
            [--ssh-port 2222] [--headless|--gui] [--native|--container]
            [--kas-file FILE] [--dry-run]
```

- Boots the uncompressed `ext4` rootfs by default; `--ovmf` boots the `wic`
  image with UEFI firmware (required for `rauc-qemux86-64`); `--wic` boots the
  `wic` image with the machine's default firmware (U-Boot for
  `rauc-qemuarm64`). `--wic` and `--ovmf` are mutually exclusive.
- Guest SSH is forwarded to `127.0.0.1:2222` in both native and container mode
  (container mode publishes loopback only and fails fast if the port is busy).
- Use `--dry-run` to print the command first.

## 1. Boot, DHCP, and SSH smoke test

```bash
./scripts/run-qemu.sh --machine qemuarm64 --dev
ssh -p 2222 -o StrictHostKeyChecking=no root@127.0.0.1
```

Inside the guest:

```bash
systemctl is-system-running          # running (or degraded: inspect failures)
cat /proc/cmdline                     # must NOT contain ip=
networkctl status eth0                # Network File: .../80-wired.network
                                      # State: routable (configured)
                                      # DHCP4 address/lease present
```

For production images, SSH must succeed only with the key from
`YOCTOKIT_SSH_AUTHORIZED_KEYS`; password login must fail.

## 2. Persistent `/data` (ro-rootfs)

Create a test disk:

```bash
truncate -s 64M data.img && mkfs.ext4 -L data data.img
./scripts/run-qemu.sh --machine qemuarm64 --dev --data-disk data.img
```

Checks:

1. `findmnt /` shows `ro`; `findmnt /data` shows the `data` label device.
2. `/data/ssh` exists (`0700`) and `findmnt /run/ssh` shows the bind mount.
3. Record `ssh-keygen -lf /data/ssh/ssh_host_ed25519_key.pub`, reboot, and
   confirm the same host key fingerprint (no host-key warning on reconnect).
4. Boot again **without** `--data-disk`: boot continues after the 30s device
   timeout (`JobRunningTimeoutSec=30s`), `/data` is not mounted, SSH still works
   with ephemeral host keys (stateless fallback).

## 3. RAUC A/B qualification (`qemux86-64` and `qemuarm64`)

Build `yoctokit-image-minimal` and `yoctokit-update-bundle` (dev mode uses keys
from `scripts/gen-dev-keys.sh`). Always boot a **scratch copy** of the deployed
`.wic` inside the repository (`.yoctokit/ab-scratch-<machine>/`) so build
artifacts stay untouched and `kas-container` sees it under `/work`. OE-Core
`runqemu` requires `-image-` or `.rootfs.` in the filename plus a matching
`.qemuboot.conf` and firmware files in the same directory. Copy once; never
re-copy or overwrite the scratch directory between reboots.

Set `machine=qemux86-64` (`rauc-qemux86-64`) or `machine=qemuarm64`
(`rauc-qemuarm64`), and run the `.qemuboot.conf` path fixup inside the same
environment that boots QEMU (inside `kas-container`, prefix `$deploy` with
`/work/`):

```bash
deploy=/work/build-dev/tmp/deploy/images/$machine
scratch=.yoctokit/ab-scratch-$machine
name=yoctokit-image-minimal-$machine.rootfs-dev
mkdir -p "$scratch"
cp "$deploy/$name.wic" "$scratch/$name-scratch.wic"
cp "$deploy/$name.qemuboot.conf" "$scratch/$name-scratch.qemuboot.conf"
# qemux86-64 (copy, don't symlink, to keep UEFI NVRAM writes out of deploy/):
cp -a "$deploy"/ovmf* "$scratch/"
# qemuarm64:
# cp -L "$deploy/u-boot.bin" "$scratch/"

python3 - "$deploy" "$scratch/$name-scratch.qemuboot.conf" "$name-scratch" <<'EOF'
import configparser, os, sys
deploy, conf, link = sys.argv[1:4]
cp = configparser.ConfigParser(); cp.optionxform = str; cp.read(conf)
bsp = cp["config_bsp"]
for k in ("staging_bindir_native", "staging_dir_host", "staging_dir_native", "uninative_loader"):
    if bsp.get(k) and not os.path.isabs(bsp[k]):
        bsp[k] = os.path.normpath(os.path.join(os.path.abspath(deploy), bsp[k]))
bsp["image_link_name"] = link
with open(conf, "w") as f: cp.write(f)
EOF
```

Boot (repeat this exact command for every reboot and cold-reboot check; for
`--native`, replace `/work/` with `$PWD/`):

```bash
# For qemuarm64: replace rauc-qemux86-64 with rauc-qemuarm64, drop `ovmf` from
# runqemu args (QB_DEFAULT_BIOS selects U-Boot), and allow up to 15 min/boot under TCG.
./scripts/yoctokit-kas.sh --container --dev --runtime-args "-p 127.0.0.1:2222:2222" shell \
  kas/base.yml:kas/machines/$machine.yml:kas/features/rauc-$machine.yml:kas/features/ro-rootfs.yml \
  -- -c "QB_SLIRP_OPT='-netdev user,id=net0,hostfwd=tcp::2222-:22' runqemu /work/$scratch/$name-scratch.qemuboot.conf wic ovmf slirp nographic"
```

| | `qemux86-64` (`rauc-qemux86-64`, GRUB) | `qemuarm64` (`rauc-qemuarm64`, U-Boot) |
| --- | --- | --- |
| Boot env (`vda1`) | `/boot/efi/EFI/BOOT/grubenv` (`grub-editenv ... list`) | `/boot/uboot/uboot.env` (`fw_printenv` / `fw_setenv`) |
| Slot vars | `ORDER`, `A_OK`/`B_OK`, `A_TRY`/`B_TRY` | `BOOT_ORDER`, `BOOT_A_LEFT`/`BOOT_B_LEFT` |
| Good state | `<slot>_OK=1`, `<slot>_TRY=0` | `BOOT_<slot>_LEFT=3` |
| Failed-boot trigger | Install to inactive slot, reboot, power off after GRUB sets `_TRY=1` before `rauc-mark-good` | From slot `B`, run `fw_setenv BOOT_B_LEFT 0` and reboot |

Checklist (both profiles):

- [ ] **Layout:** `lsblk` shows `/dev/vda1` (boot/EFI), `/dev/vda2` (slot A),
      `/dev/vda3` (slot B), `/dev/vda4` (`data`).
- [ ] **Initial status:** `rauc status` shows booted slot `A` and compatible
      `yoctokit-<machine>`.
- [ ] **Boot env writable:** boot env is writable in slot `A` **and** later in
      slot `B` (`findmnt /boot/efi` + `grub-editenv ... list` for GRUB;
      `fw_setenv YK_PROBE A && fw_printenv YK_PROBE` for U-Boot).
- [ ] **Untrusted-bundle rejection:** a bundle signed by a different CA fails
      `rauc install` with a signature/verification error and leaves slots and
      boot env unchanged.
- [ ] **Install & mark good:** `scp -P 2222 <bundle>.raucb root@127.0.0.1:/data/update.raucb`,
      `rauc install /data/update.raucb`, reboot; `rauc status` shows slot `B`,
      `rauc-mark-good` succeeded, and boot env shows slot `B` good.
- [ ] **Cold reboot:** power off QEMU and boot the same scratch `.wic` again;
      slot order (`B A`) and `rauc status` persist and boot slot `B`.
- [ ] **Failed-boot fallback:** trigger the unconfirmed/exhausted boot from the
      table above; bootloader skips the failed slot and `rauc status` confirms
      fallback to the previously good slot.

When done, delete `.yoctokit/ab-scratch-<machine>/` (gitignored).

Report every item with the command output; mark the profile
`support_tier: verified` in `catalog.yaml` only for exact combinations that
passed.
