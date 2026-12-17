# Agent Instructions

This is a YoctoKit customer product repository.

- Product configuration lives in `kas/product.yml`; product recipes live in `meta-starter/`.
- Build with `./scripts/build.sh build` (add `--dev` for a development image in `build-dev/`).
- Before adding features, read the gitignored YoctoKit checkout:
  - `sources/yoctokit/catalog.yaml` lists available machines, features and their kas files.
  - `sources/yoctokit/skills/` contains task-specific guidance.
- Never edit anything under `sources/`. It is fetched and pinned by kas; local changes are refused by `scripts/build.sh`. Customize via `kas/product.yml` and `meta-starter/` (bbappends) instead.
- Never commit `build/`, `build-dev/`, `sources/`, `keys/` or `.yoctokit/`.
