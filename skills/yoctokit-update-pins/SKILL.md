---
name: yoctokit-update-pins
description: Safely update YoctoKit upstream layer pins (kas/repos/*.yml), a customer repo's repos.yoctokit.commit, or the starter template pin after a release tag, with fast-forward ancestry checks and validation before committing.
---

# Updating YoctoKit Pins

Pins are full 40-character commit SHAs. A pin update must only move forward
along the pinned branch and must be validated before it is committed.

## 1. Inspect upstream in isolation

Never inspect upstream inside `sources/` or a working build. Use a scratch
clone:

```bash
tmp=$(mktemp -d)
git clone --bare --branch wrynose <upstream-url> "$tmp/repo.git"
git -C "$tmp/repo.git" log --oneline <old-sha>..wrynose
```

Read the log for layer renames, `LAYERSERIES_COMPAT` changes, removed recipes,
and security fixes. Summarize them for the user.

## 2. Fast-forward ancestry check

The old pin must be an ancestor of the new one:

```bash
git -C "$tmp/repo.git" merge-base --is-ancestor <old-sha> <new-sha> \
  && echo fast-forward || echo "NOT a fast-forward: stop and ask"
```

If the check fails (force-push, wrong branch), stop and ask the user.

## 3. Update the pin

- **YoctoKit maintainers:** edit `commit:` in the matching `kas/repos/*.yml`
  (`bitbake`, `openembedded-core`, `meta-openembedded`, `meta-yocto`,
  `meta-raspberrypi`, `meta-rauc`, `meta-virtualization`). Keep `branch:` and
  `layers: {}` unchanged.
- **Customer repos:** edit `repos.yoctokit.commit` in `kas/product.yml` to a
  YoctoKit release commit on `main`. Remove stale kas lockfiles
  (`kas/product.lock.yml`) or regenerate them with `kas lock`. Then run
  `./scripts/build.sh checkout`.
- **Post-tag release step (YoctoKit maintainers):** a commit cannot contain its
  own SHA, so after tagging a release, make a follow-up commit that sets
  `repos.yoctokit.commit` in `examples/starter/kas/product.yml` to the tagged
  release commit.

## 4. Validate

In the YoctoKit repository:

```bash
./scripts/validate.sh --ci      # Tier 0: catalog, pins, kas composition, scripts
./scripts/validate.sh --parse   # Tier 1 (local): BitBake parse, bitbake -e, yocto-check-layer
bash tests/verify_starter_local.sh   # after updating the starter pin
```

In a customer repo, at minimum run `./scripts/build.sh --dry-run build` and a
parse (`./scripts/build.sh shell -- -c "bitbake -p"`), then a QEMU smoke test
with the `yoctokit-qemu-test` skill.

## 5. Commit

List each old and new SHA and a short upstream changelog in the message. Do not
mix pin bumps with feature changes.

Pin bumps that only edit `kas/repos/*.yml` share one commit. A bump that also
changes a recipe in this repo (`.bb`, `.bbappend`, `.inc`, or recipe class) is
its own commit, including those recipe changes.
