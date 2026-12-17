# RAUC A/B Updates

YoctoKit provides three RAUC features (see [catalog.yaml](../catalog.yaml)):

| Feature | Purpose |
| --- | --- |
| `rauc` | Generic foundation: `rauc` in `DISTRO_FEATURES`, `rauc` + `rauc-mark-good` packages, keyring wiring, image and bundle signing QA. Bootloader and slot layout are yours (`YOCTOKIT_RAUC_CUSTOM_BOARD = "1"`). |
| `rauc-qemux86-64` | Complete reference A/B profile for `MACHINE = "qemux86-64"`: GRUB-EFI + OVMF, `/dev/vda2` (A), `/dev/vda3` (B), `/data` on `/dev/vda4`, shared `/boot/efi/EFI/BOOT/grubenv`, and the `yoctokit-update-bundle` recipe. |
| `rauc-qemuarm64` | Complete reference A/B profile for `MACHINE = "qemuarm64"`: U-Boot (`QB_DEFAULT_BIOS = "u-boot.bin"`, `QB_DRIVE_TYPE = "/dev/vd"`) + `boot.scr`, `/dev/vda2` (A), `/dev/vda3` (B), `/data` on `/dev/vda4`, shared `/boot/uboot/uboot.env` on the FAT partition `/dev/vda1`, and the `yoctokit-update-bundle` recipe. |

Enable at most one reference profile; each refuses to parse on any other
`MACHINE`.

## Keys

### Development

```bash
./scripts/gen-dev-keys.sh          # writes keys/dev-key.pem, dev-cert.pem, dev-keyring.pem
./scripts/build.sh --dev build
```

The certificates are stamped `CN=YoctoKit-UNOFFICIAL-DEV`. `keys/` is
gitignored. Dev builds use them automatically.

### Production

Production builds refuse to parse without a keyring:

```yaml
local_conf_header:
  90-product-rauc: |
    YOCTOKIT_RAUC_KEYRING = "${YOCTOKIT_REPO_ROOT}/meta-<product>/files/rauc/ca.cert.pem"
    RAUC_KEY_FILE = "pkcs11:token=prod;object=rauc-signing"
    RAUC_CERT_FILE = "/secure/rauc/signing.cert.pem"
```

- Commit the **public** CA keyring in a tracked path such as
  `meta-<product>/files/`; `keys/` is gitignored and must hold only local
  development material.
- YoctoKit follows meta-rauc's pattern: the keyring directory is prepended to
  `FILESEXTRAPATHS` for `rauc-conf` and its basename becomes
  `RAUC_KEYRING_FILE`, so it installs to `/usr/lib/rauc/<basename>`.
- Signing keys never belong in git. `RAUC_KEY_FILE` / `RAUC_CERT_FILE` may be
  `pkcs11:` URIs for HSMs; file checksum and PEM QA are then skipped.
- If you install the keyring yourself (another recipe or a `rauc-conf`
  bbappend in your layer), set `YOCTOKIT_RAUC_KEYRING_MANAGED = "0"`.

### Production key QA

1. **Parse:** prod + `rauc` with `YOCTOKIT_RAUC_KEYRING` unset or missing fails
   immediately (unless `YOCTOKIT_RAUC_KEYRING_MANAGED = "0"`).
2. **`do_image_qa`:** a prod image whose keyring contains a
   `YoctoKit-UNOFFICIAL-DEV` certificate fails.
3. **`do_bundle`:** a prod bundle signed with a `YoctoKit-UNOFFICIAL-DEV`
   certificate fails. Rotating key/cert at the same path re-runs `do_bundle`.

## Layout knobs (`rauc-qemux86-64`)

- `YOCTOKIT_RAUC_WKS` (default `yoctokit-rauc-qemux86-64.wks.in`): YoctoKit
  sets `WKS_FILE = "${YOCTOKIT_RAUC_WKS}"` with a hard `=`, so override the
  knob, not `WKS_FILE`.
- `YOCTOKIT_RAUC_GRUB_CFG`: GRUB A/B script embedded in the ESP.
- `YOCTOKIT_RAUC_COMPATIBLE` (default `yoctokit-qemux86-64`): set your own
  product compatible string before shipping.

## Layout knobs (`rauc-qemuarm64`)

- `YOCTOKIT_RAUC_WKS` (default `yoctokit-rauc-qemuarm64.wks.in`): same hard
  `WKS_FILE` rule as above.
- `QB_DEFAULT_BIOS` (default `u-boot.bin`): QEMU loads U-Boot, which runs
  `boot.scr` from the FAT partition.
- `YOCTOKIT_RAUC_COMPATIBLE` (default `yoctokit-qemuarm64`).

`boot.scr` reads `BOOT_ORDER`, `BOOT_A_LEFT` and `BOOT_B_LEFT` from
`uboot.env`, boots the first slot with attempts left, decrements its counter,
and saves the environment. `rauc-mark-good` resets the counter (`3`). In
Linux, `fw_printenv` / `fw_setenv` use `/etc/fw_env.config`, which points at
`/boot/uboot/uboot.env`.

## Adapting the U-Boot pattern to real ARM boards

`rauc-qemuarm64` is a template, not a BSP. On a real board, enable only `rauc`,
set `YOCTOKIT_RAUC_CUSTOM_BOARD = "1"`, and port these pieces into your own
layer:

- **Storage device:** replace `virtio 0:<part>` in `boot.cmd` with the board
  device (for example `mmc 0:<part>`) and the kernel `root=/dev/vda<part>`
  with the matching `/dev/mmcblk0p<part>`; update your `.wks` accordingly.
- **Environment location:** keep `uboot.env` as a file on a FAT boot
  partition, or store it in a raw env partition/offset; either way the U-Boot
  `CONFIG_ENV_*` settings and `/etc/fw_env.config` must describe the same
  location and size.
- **`boot.cmd`:** load the board device tree (`${fdtfile}` to
  `${fdt_addr_r}`) instead of the QEMU-provided FDT, then
  `booti ${kernel_addr_r} - ${fdt_addr_r}`.
- **`system.conf`:** keep `bootloader=uboot` and set your slot devices,
  `bootname`s (`A`/`B`) and compatible string.

## Build and install

```bash
./scripts/build.sh --dev build
./scripts/build.sh --dev shell -- -c "bitbake yoctokit-update-bundle"
```

Install inside the device with `rauc install <bundle>.raucb`, reboot, and let
`rauc-mark-good` confirm the slot. The full qualification checklist lives in
[skills/yoctokit-qemu-test/SKILL.md](../skills/yoctokit-qemu-test/SKILL.md).
RAUC status is stored on `/data/rauc`; see [ro-rootfs.md](ro-rootfs.md).
