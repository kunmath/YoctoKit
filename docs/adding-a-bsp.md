# Adding a Vendor BSP

YoctoKit maintains a few reference machines (see [catalog.yaml](../catalog.yaml)).
Any other board (NXP i.MX, TI Sitara, STM32MP, Rockchip, ...) is added in the
**customer repository**, never inside `sources/`.

Agents should follow the
[`yoctokit-add-bsp`](../skills/yoctokit-add-bsp/SKILL.md) skill, which
discovers the layer via the OpenEmbedded Layer Index, pins verified SHAs, and
asks for human approval before editing. This page is the concise human
reference.

## 1. Pick a Wrynose-compatible BSP

The vendor layer must declare `LAYERSERIES_COMPAT_<layer>` containing
`wrynose`. If it only lists older series, either use the vendor's Wrynose
branch or carry a compatibility fix in your own fork; do not override
`LAYERSERIES_COMPAT` blindly.

## 2. Add repos and layers to `kas/product.yml`

```yaml
header:
  version: 23
  includes:
    - repo: yoctokit
      file: kas/base.yml
    - repo: yoctokit
      file: kas/features/ssh.yml

machine: imx8mp-evk

repos:
  meta-freescale:
    url: https://github.com/Freescale/meta-freescale.git
    branch: wrynose
    commit: <40-char sha>
    layers:
      .:
  # plus any layers the BSP's LAYERDEPENDS requires (for example meta-oe):
  # include YoctoKit's kas/layers/meta-oe.yml rather than re-declaring it.
```

- Do not include a `kas/machines/*.yml` file from YoctoKit; set `machine:`
  directly (or in your own `kas/machine.yml`).
- Reuse YoctoKit `kas/layers/*.yml` includes for shared layers so pins stay
  consistent.
- Pin every repo to a full commit SHA.

## 3. Layer priority

Choose `BBFILE_PRIORITY` per project. `meta-yoctokit` uses `6` and
`meta-raspberrypi` uses `9`; vendor BSPs vary. Do not assume a fixed number
beats every vendor layer. If a product `.bbappend` or recipe must win, check
with `bitbake-layers show-layers` and `bitbake-layers show-overlayed`, and set
your product layer's priority accordingly.

## 4. Machine-specific product settings

Put board settings in a `90-product` block or in a product machine include:

```yaml
local_conf_header:
  90-product-bsp: |
    LICENSE_FLAGS_ACCEPTED += "<flag>"   # only after a human accepted it
```

Commercial or firmware license flags must be accepted by a human.

## 5. RAUC on custom boards

The `rauc-qemux86-64` profile is only valid on `qemux86-64`. For any other
board, enable the generic `rauc` feature, provide your own bootloader
integration, slot layout (`system.conf`), and WKS, then confirm this with:

```bitbake
YOCTOKIT_RAUC_CUSTOM_BOARD = "1"
```

Without it, parse fails on purpose. See [rauc-updates.md](rauc-updates.md).

## 6. Verify

Run `./scripts/build.sh --dry-run build`, a parse
(`./scripts/build.sh shell -- -c "bitbake -p"`), then a full build. Record the
board as verified only after it boots on hardware.
