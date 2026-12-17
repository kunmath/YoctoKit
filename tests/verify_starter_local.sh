#!/usr/bin/env bash
# Local on-demand verification script for examples/starter/.
# Not invoked by CI (.github/workflows/ci.yml) or scripts/validate.sh --ci.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
STARTER_DIR="${REPO_ROOT}/examples/starter"

TMP_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/yoctokit-starter-verify.XXXXXX")"
cleanup() {
    rm -rf "$TMP_ROOT"
}
trap cleanup EXIT

PASS_COUNT=0
FAIL_COUNT=0

pass() {
    PASS_COUNT=$((PASS_COUNT + 1))
    printf 'PASS: %s\n' "$1"
}

fail() {
    FAIL_COUNT=$((FAIL_COUNT + 1))
    printf 'FAIL: %s\n' "$1" >&2
}

assert_contains() {
    local haystack="$1"
    local needle="$2"
    local label="$3"
    if [[ "$haystack" == *"$needle"* ]]; then
        return 0
    fi
    fail "${label}: expected output to contain '${needle}', got: ${haystack}"
    return 1
}

assert_not_contains() {
    local haystack="$1"
    local needle="$2"
    local label="$3"
    if [[ "$haystack" != *"$needle"* ]]; then
        return 0
    fi
    fail "${label}: expected output NOT to contain '${needle}', got: ${haystack}"
    return 1
}

# ---------------------------------------------------------------------------
# 1. Required files exist in examples/starter/
# ---------------------------------------------------------------------------
test_required_files() {
    local label="required examples/starter files"
    local required=(
        "kas/product.yml"
        "scripts/build.sh"
        ".gitignore"
        "AGENTS.md"
        "README.md"
        "meta-starter/conf/layer.conf"
        "meta-starter/conf/distro/starter.conf"
        "meta-starter/recipes-core/images/starter-image.bb"
        "meta-starter/recipes-apps/hello-starter/hello-starter_1.0.bb"
        "meta-starter/recipes-apps/hello-starter/files/hello-starter.sh"
        "meta-starter/recipes-apps/hello-starter/files/hello-starter.service"
    )
    local missing=()
    local rel
    for rel in "${required[@]}"; do
        if [[ ! -f "${STARTER_DIR}/${rel}" ]]; then
            missing+=("$rel")
        fi
    done

    if [[ ${#missing[@]} -gt 0 ]]; then
        fail "${label}: missing files under examples/starter/: ${missing[*]}"
        return 0
    fi

    if [[ ! -x "${STARTER_DIR}/scripts/build.sh" ]]; then
        fail "${label}: examples/starter/scripts/build.sh is not executable"
        return 0
    fi

    pass "$label"
}

# ---------------------------------------------------------------------------
# 2. Shell syntax (bash -n) and shellcheck (when installed) on build.sh
# ---------------------------------------------------------------------------
test_build_sh_lint() {
    local label="examples/starter/scripts/build.sh lint"
    local script="${STARTER_DIR}/scripts/build.sh"
    if [[ ! -f "$script" ]]; then
        fail "${label}: missing ${script}"
        return 0
    fi

    local out=""
    if ! out="$(bash -n "$script" 2>&1)"; then
        fail "${label}: bash -n failed: ${out}"
        return 0
    fi

    if command -v shellcheck >/dev/null 2>&1; then
        if ! out="$(shellcheck "$script" 2>&1)"; then
            fail "${label}: shellcheck failed: ${out}"
            return 0
        fi
    else
        printf 'INFO: shellcheck not installed; skipped shellcheck on %s\n' "$script"
    fi

    pass "$label"
}

# ---------------------------------------------------------------------------
# 3. AGENTS.md guidance checks
# ---------------------------------------------------------------------------
test_agents_md() {
    local label="examples/starter/AGENTS.md guidance"
    local agents="${STARTER_DIR}/AGENTS.md"
    if [[ ! -f "$agents" ]]; then
        fail "${label}: missing ${agents}"
        return 0
    fi

    local content
    content="$(cat "$agents")"
    assert_contains "$content" "sources/yoctokit/catalog.yaml" "$label" || return 0
    assert_contains "$content" "sources/yoctokit/skills/" "$label" || return 0

    if ! grep -Eiq '(do not|don'\''t|never|forbid|must not|read-only).*sources/|sources/.*(do not|don'\''t|never|forbid|must not|read-only)' "$agents"; then
        fail "${label}: AGENTS.md must explicitly forbid editing under sources/"
        return 0
    fi

    pass "$label"
}

# ---------------------------------------------------------------------------
# 4. kas/product.yml and meta-starter/ hygiene checks
# ---------------------------------------------------------------------------
test_starter_hygiene() {
    local label="kas/product.yml and meta-starter hygiene"
    if [[ ! -d "$STARTER_DIR" ]]; then
        fail "${label}: missing ${STARTER_DIR}"
        return 0
    fi

    local out=""
    if ! out="$(python3 - "$STARTER_DIR" <<'PY' 2>&1
import os
import re
import sys
import yaml

starter = sys.argv[1]

product_yml = os.path.join(starter, "kas", "product.yml")
with open(product_yml, encoding="utf-8") as fh:
    cfg = yaml.safe_load(fh)

assert isinstance(cfg, dict), "kas/product.yml must parse to a YAML mapping"
assert cfg.get("distro") == "starter", f"expected distro='starter', got {cfg.get('distro')!r}"
assert cfg.get("target") == "starter-image", f"expected target='starter-image', got {cfg.get('target')!r}"

repos = cfg.get("repos") or {}
yk = repos.get("yoctokit") or {}
assert yk.get("url") == "https://github.com/kunmath/YoctoKit.git", (
    f"unexpected yoctokit url: {yk.get('url')!r}"
)
assert yk.get("branch") == "main", f"unexpected yoctokit branch: {yk.get('branch')!r}"
commit = str(yk.get("commit") or "")
assert re.fullmatch(r"[0-9a-f]{40}", commit), f"expected 40-char hex commit SHA, got {commit!r}"

includes = (cfg.get("header") or {}).get("includes") or []
inc_files = set()
for item in includes:
    if isinstance(item, dict) and item.get("repo") == "yoctokit" and item.get("file"):
        inc_files.add(item["file"])
for needed in ("kas/base.yml", "kas/machines/qemuarm64.yml", "kas/features/ssh.yml"):
    assert needed in inc_files, f"kas/product.yml missing yoctokit include {needed!r}; found {sorted(inc_files)}"

has_meta_starter = False
for rname, rspec in repos.items():
    if not isinstance(rspec, dict):
        continue
    layers = rspec.get("layers") or {}
    if isinstance(layers, dict) and "meta-starter" in layers and not rspec.get("url"):
        has_meta_starter = True
assert has_meta_starter, "kas/product.yml must self-reference meta-starter in repos"

with open(os.path.join(starter, "meta-starter", "conf", "layer.conf"), encoding="utf-8") as fh:
    layer_conf = fh.read()
dep_match = re.search(r'LAYERDEPENDS_starter\s*=\s*"([^"]+)"', layer_conf)
assert dep_match, "layer.conf missing LAYERDEPENDS_starter"
deps = set(dep_match.group(1).split())
assert {"core", "yoctokit"}.issubset(deps), f"LAYERDEPENDS_starter must include core and yoctokit, got {deps}"
assert re.search(r'LAYERSERIES_COMPAT_starter\s*=\s*"wrynose"', layer_conf), (
    'layer.conf must set LAYERSERIES_COMPAT_starter = "wrynose"'
)

with open(os.path.join(starter, "meta-starter", "conf", "distro", "starter.conf"), encoding="utf-8") as fh:
    distro_conf = fh.read()
assert "require conf/distro/include/yoctokit-base.inc" in distro_conf, (
    "starter.conf must require conf/distro/include/yoctokit-base.inc"
)

with open(os.path.join(starter, "meta-starter", "recipes-core", "images", "starter-image.bb"), encoding="utf-8") as fh:
    image_bb = fh.read()
assert re.search(r"^\s*inherit\s+yoctokit-image\b", image_bb, re.MULTILINE), (
    "starter-image.bb must inherit yoctokit-image"
)
assert "hello-starter" in image_bb, "starter-image.bb must install hello-starter"

with open(
    os.path.join(starter, "meta-starter", "recipes-apps", "hello-starter", "hello-starter_1.0.bb"),
    encoding="utf-8",
) as fh:
    recipe_bb = fh.read()
assert re.search(r'^\s*S\s*=\s*"\$\{UNPACKDIR\}"', recipe_bb, re.MULTILINE), (
    'hello-starter_1.0.bb must explicitly set S = "${UNPACKDIR}"'
)
assert "${systemd_system_unitdir}" in recipe_bb, (
    "hello-starter_1.0.bb must use ${systemd_system_unitdir}"
)
PY
    )"; then
        fail "${label}: ${out}"
        return 0
    fi

    pass "$label"
}

# ---------------------------------------------------------------------------
# 5. YOCTOKIT_DIR direct dispatch, CI=true guard, external --build-dir, kas dump
# ---------------------------------------------------------------------------
test_local_yoctokit_dir_and_kas_dump() {
    local label="YOCTOKIT_DIR direct dispatch, CI guard, and kas dump"
    if [[ ! -d "$STARTER_DIR" ]]; then
        fail "${label}: missing ${STARTER_DIR}"
        return 0
    fi

    local cust="${TMP_ROOT}/starter-local"
    local ext_build="${TMP_ROOT}/external-build"
    cp -a "$STARTER_DIR" "$cust"
    git -C "$cust" init -q

    # 5a. Prod dry-run via YOCTOKIT_DIR
    local out="" rc=0
    out="$(
        cd "$cust"
        env -u YOCTOKIT_DEV -u KAS_BUILD_DIR -u CI YOCTOKIT_DIR="$REPO_ROOT" \
            ./scripts/build.sh --native --dry-run build 2>&1
    )" || rc=$?
    if [[ "$rc" -ne 0 ]]; then
        fail "${label} (prod dry-run): exited ${rc}: ${out}"
        return 0
    fi
    assert_contains "$out" "YOCTOKIT_DEV=0" "${label} (prod dry-run)" || return 0
    assert_contains "$out" "KAS_BUILD_DIR=${cust}/build " "${label} (prod dry-run)" || return 0
    assert_contains "$out" "kas build kas/product.yml:.yoctokit/local.yml" "${label} (prod dry-run)" || return 0
    if [[ -d "${cust}/sources/yoctokit" ]]; then
        fail "${label} (prod dry-run): YOCTOKIT_DIR dispatch must skip remote checkout of sources/yoctokit"
        return 0
    fi

    # 5b. Dev dry-run via YOCTOKIT_DIR
    out=""
    rc=0
    out="$(
        cd "$cust"
        env -u YOCTOKIT_DEV -u KAS_BUILD_DIR -u CI YOCTOKIT_DIR="$REPO_ROOT" \
            ./scripts/build.sh --dev --native --dry-run build 2>&1
    )" || rc=$?
    if [[ "$rc" -ne 0 ]]; then
        fail "${label} (dev dry-run): exited ${rc}: ${out}"
        return 0
    fi
    assert_contains "$out" "YOCTOKIT_DEV=1" "${label} (dev dry-run)" || return 0
    assert_contains "$out" "KAS_BUILD_DIR=${cust}/build-dev " "${label} (dev dry-run)" || return 0

    # 5c. External --build-dir must still write .yoctokit/local.yml inside temp customer repo
    rm -rf "${cust}/.yoctokit"
    mkdir -p "$ext_build"
    out=""
    rc=0
    out="$(
        cd "$cust"
        env -u YOCTOKIT_DEV -u KAS_BUILD_DIR -u CI YOCTOKIT_DIR="$REPO_ROOT" \
            ./scripts/build.sh --native --build-dir "$ext_build" --dry-run build 2>&1
    )" || rc=$?
    if [[ "$rc" -ne 0 ]]; then
        fail "${label} (external --build-dir): exited ${rc}: ${out}"
        return 0
    fi
    assert_contains "$out" "KAS_BUILD_DIR=${ext_build} " "${label} (external --build-dir)" || return 0
    if [[ ! -f "${cust}/.yoctokit/local.yml" ]]; then
        fail "${label} (external --build-dir): expected ${cust}/.yoctokit/local.yml to be created"
        return 0
    fi
    if [[ -e "${ext_build}/.yoctokit/local.yml" ]]; then
        fail "${label} (external --build-dir): .yoctokit/local.yml must NOT be created inside external build dir"
        return 0
    fi

    # 5d. CI=true guard with YOCTOKIT_DIR
    out=""
    rc=0
    out="$(
        cd "$cust"
        env -u YOCTOKIT_DEV -u KAS_BUILD_DIR CI=true YOCTOKIT_DIR="$REPO_ROOT" \
            ./scripts/build.sh --native --dry-run build 2>&1
    )" || rc=$?
    if [[ "$rc" -eq 0 ]]; then
        fail "${label} (CI guard): expected non-zero exit when CI=true and YOCTOKIT_DIR is set"
        return 0
    fi
    assert_contains "$out" "CI" "${label} (CI guard)" || return 0

    # 5e. Real offline kas dump verifying starter composition
    if ! command -v kas >/dev/null 2>&1; then
        fail "${label} (kas dump): 'kas' executable not found on PATH"
        return 0
    fi
    local dump_json=""
    rc=0
    dump_json="$(
        cd "$cust"
        env -u YOCTOKIT_DEV kas dump \
            --skip finish_setup_repos \
            --skip repos_checkout \
            --format json \
            kas/product.yml:.yoctokit/local.yml 2>"${TMP_ROOT}/kas-dump.err"
    )" || rc=$?
    if [[ "$rc" -ne 0 ]]; then
        fail "${label} (kas dump): kas dump exited ${rc}: ${dump_json} $(cat "${TMP_ROOT}/kas-dump.err")"
        return 0
    fi

    local check_out=""
    if ! check_out="$(python3 - "$cust" "$dump_json" <<'PY' 2>&1
import json
import os
import sys

cust = os.path.realpath(sys.argv[1])
data = json.loads(sys.argv[2])

assert data.get("distro") == "starter", f"expected distro='starter', got {data.get('distro')!r}"
assert data.get("target") == "starter-image", f"expected target='starter-image', got {data.get('target')!r}"
env_map = data.get("env") or {}
assert str(env_map.get("YOCTOKIT_DEV")) == "0", f"expected env.YOCTOKIT_DEV=='0', got {env_map.get('YOCTOKIT_DEV')!r}"

repos = data.get("repos") or {}
meta_starter_ok = False
for rname, rspec in repos.items():
    if not isinstance(rspec, dict):
        continue
    layers = rspec.get("layers") or {}
    if isinstance(layers, dict) and "meta-starter" in layers:
        rpath = rspec.get("path")
        if rpath is None:
            resolved = cust
        elif os.path.isabs(rpath):
            resolved = os.path.realpath(rpath)
        else:
            resolved = os.path.realpath(os.path.join(cust, rpath))
        assert resolved == cust, f"meta-starter repo resolved to {resolved!r}, expected {cust!r}"
        assert os.path.isdir(os.path.join(resolved, "meta-starter")), "meta-starter dir missing"
        meta_starter_ok = True
        break

assert meta_starter_ok, f"meta-starter layer not found in kas dump repos: {list(repos.keys())}"
PY
    )"; then
        fail "${label} (kas dump assertions): ${check_out}"
        return 0
    fi

    pass "$label"
}

# ---------------------------------------------------------------------------
# 6. Stale-checkout + lockfile pin-mismatch, --dev & --build-dir isolation,
#    and dirty sources/yoctokit refusal (offline file:// bare git repo)
# ---------------------------------------------------------------------------
test_sync_isolation_and_dirty_refusal() {
    local label="stale-checkout sync, build-dir isolation, and dirty refusal"
    if [[ ! -d "$STARTER_DIR" ]]; then
        fail "${label}: missing ${STARTER_DIR}"
        return 0
    fi

    # Build a local bare git repo with commits C1 and C2
    local bare="${TMP_ROOT}/yoctokit.git"
    local work="${TMP_ROOT}/yk-work"
    git init --bare -q -b main "$bare"
    git clone -q "$bare" "$work"
    git -C "$work" config user.name "YoctoKit Test"
    git -C "$work" config user.email "test@yoctokit.invalid"

    mkdir -p "${work}/scripts"
    cat > "${work}/scripts/yoctokit-kas.sh" <<'EOF'
#!/usr/bin/env bash
printf 'YK_HELPER_MARKER=C1 ARGS=%s\n' "$*"
EOF
    chmod +x "${work}/scripts/yoctokit-kas.sh"
    git -C "$work" add scripts/yoctokit-kas.sh
    git -C "$work" commit -q -m "commit C1"
    local c1
    c1="$(git -C "$work" rev-parse HEAD)"
    git -C "$work" push -q origin main

    # Set up temp customer repo with sources/yoctokit cloned at C1 (before C2 exists!)
    local cust="${TMP_ROOT}/starter-sync"
    cp -a "$STARTER_DIR" "$cust"
    git -C "$cust" init -q
    mkdir -p "${cust}/sources"
    git clone -q "$bare" "${cust}/sources/yoctokit"
    git -C "${cust}/sources/yoctokit" checkout -q "$c1"

    # Now create and push C2 in the bare repo (not yet fetched into sources/yoctokit)
    cat > "${work}/scripts/yoctokit-kas.sh" <<'EOF'
#!/usr/bin/env bash
printf 'YK_HELPER_MARKER=C2 ARGS=%s\n' "$*"
EOF
    chmod +x "${work}/scripts/yoctokit-kas.sh"
    git -C "$work" add scripts/yoctokit-kas.sh
    git -C "$work" commit -q -m "commit C2"
    local c2
    c2="$(git -C "$work" rev-parse HEAD)"
    git -C "$work" push -q origin main

    # Rewrite customer kas/product.yml url/commit to point to local bare repo at C1,
    # and add kas/product.lock.yml overriding commit to C2 (tests lockfile precedence).
    python3 - "${cust}/kas/product.yml" "file://${bare}" "$c1" <<'PY'
import sys, yaml
path, url, c1 = sys.argv[1:4]
with open(path, encoding="utf-8") as fh:
    data = yaml.safe_load(fh)
data["repos"]["yoctokit"]["url"] = url
data["repos"]["yoctokit"]["commit"] = c1
with open(path, "w", encoding="utf-8") as fh:
    yaml.safe_dump(data, fh, default_flow_style=False, sort_keys=False)
PY

    cat > "${cust}/kas/product.lock.yml" <<EOF
header:
  version: 23

overrides:
  repos:
    yoctokit:
      commit: "${c2}"
EOF

    # 6a. --dry-run must detect pin mismatch, print planned checkout, and perform ZERO fetch/checkout
    local out="" rc=0
    out="$(
        cd "$cust"
        env -u YOCTOKIT_DIR -u YOCTOKIT_DEV -u KAS_BUILD_DIR -u CI \
            ./scripts/build.sh --native --dry-run build 2>&1
    )" || rc=$?
    if [[ "$rc" -ne 0 ]]; then
        fail "${label} (dry-run pin mismatch): exited ${rc}: ${out}"
        return 0
    fi
    if ! grep -Eiq 'checkout' <<<"$out"; then
        fail "${label} (dry-run pin mismatch): expected planned checkout in output, got: ${out}"
        return 0
    fi
    if ! grep -Eiq "(mismatch|stale|out[- ]of[- ]sync|differs|${c2})" <<<"$out"; then
        fail "${label} (dry-run pin mismatch): expected pin-mismatch notice in output, got: ${out}"
        return 0
    fi
    local head_after_dry
    head_after_dry="$(git -C "${cust}/sources/yoctokit" rev-parse HEAD)"
    if [[ "$head_after_dry" != "$c1" ]]; then
        fail "${label} (dry-run pin mismatch): sources/yoctokit HEAD mutated from ${c1} to ${head_after_dry}"
        return 0
    fi
    if git -C "${cust}/sources/yoctokit" cat-file -e "${c2}^{commit}" 2>/dev/null; then
        fail "${label} (dry-run pin mismatch): dry-run fetched commit ${c2} into sources/yoctokit"
        return 0
    fi

    # 6a'. Container checkout must forward YOCTOKIT_DEV via --runtime-args
    rc=0
    out="$(
        cd "$cust"
        env -u YOCTOKIT_DIR -u YOCTOKIT_DEV -u KAS_BUILD_DIR -u CI \
            ./scripts/build.sh --container --dev --dry-run build 2>&1
    )" || rc=$?
    if [[ "$rc" -ne 0 ]]; then
        fail "${label} (container dev dry-run): exited ${rc}: ${out}"
        return 0
    fi
    assert_contains "$out" "kas-container --runtime-args -e YOCTOKIT_DEV=1 checkout" "${label} (container dev dry-run)" || return 0

    # Create an offline stub `kas` on PATH to record checkout env/args and advance sources/yoctokit
    local stub_bin="${TMP_ROOT}/stub-bin"
    mkdir -p "$stub_bin"
    cat > "${stub_bin}/kas" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
{
    printf 'ARGS=%s\n' "$*"
    printf 'KAS_BUILD_DIR=%s\n' "${KAS_BUILD_DIR:-}"
    printf 'YOCTOKIT_DEV=%s\n' "${YOCTOKIT_DEV:-}"
} >> "${STUB_LOG}"
if [[ "${1:-}" == "checkout" ]]; then
    if [[ -n "${KAS_BUILD_DIR:-}" ]]; then
        mkdir -p "${KAS_BUILD_DIR}/conf"
        printf 'checked-out\n' > "${KAS_BUILD_DIR}/conf/stub-checkout.marker"
    fi
    git -C "${PWD}/sources/yoctokit" fetch -q origin
    git -C "${PWD}/sources/yoctokit" checkout -q "${STUB_TARGET_COMMIT}"
fi
EOF
    chmod +x "${stub_bin}/kas"

    # 6b. Real --dev invocation: checkout uses build-dev & YOCTOKIT_DEV=1, never touches build/,
    #     advances sources/yoctokit to C2, and execs the C2 helper.
    local dev_log="${TMP_ROOT}/stub-kas-dev.log"
    out=""
    rc=0
    out="$(
        cd "$cust"
        env -u YOCTOKIT_DIR -u YOCTOKIT_DEV -u KAS_BUILD_DIR -u CI \
            PATH="${stub_bin}:${PATH}" \
            STUB_LOG="$dev_log" \
            STUB_TARGET_COMMIT="$c2" \
            ./scripts/build.sh --dev --native build 2>&1
    )" || rc=$?
    if [[ "$rc" -ne 0 ]]; then
        fail "${label} (--dev sync): exited ${rc}: ${out}"
        return 0
    fi
    if [[ ! -f "$dev_log" ]]; then
        fail "${label} (--dev sync): stub kas was not invoked for checkout"
        return 0
    fi
    local dev_log_content
    dev_log_content="$(cat "$dev_log")"
    assert_contains "$dev_log_content" "ARGS=checkout" "${label} (--dev sync)" || return 0
    assert_contains "$dev_log_content" "YOCTOKIT_DEV=1" "${label} (--dev sync)" || return 0
    assert_contains "$dev_log_content" "KAS_BUILD_DIR=${cust}/build-dev" "${label} (--dev sync)" || return 0
    if [[ -e "${cust}/build" ]]; then
        fail "${label} (--dev sync): --dev checkout must NOT create or clobber ${cust}/build"
        return 0
    fi
    local head_after_dev
    head_after_dev="$(git -C "${cust}/sources/yoctokit" rev-parse HEAD)"
    if [[ "$head_after_dev" != "$c2" ]]; then
        fail "${label} (--dev sync): expected HEAD=${c2}, got ${head_after_dev}"
        return 0
    fi
    assert_contains "$out" "YK_HELPER_MARKER=C2" "${label} (--dev sync)" || return 0

    # 6c. Real explicit --build-dir invocation passes custom KAS_BUILD_DIR to checkout
    git -C "${cust}/sources/yoctokit" checkout -q "$c1"
    local custom_build="${TMP_ROOT}/custom-build-dir"
    local custom_log="${TMP_ROOT}/stub-kas-custom.log"
    out=""
    rc=0
    out="$(
        cd "$cust"
        env -u YOCTOKIT_DIR -u YOCTOKIT_DEV -u KAS_BUILD_DIR -u CI \
            PATH="${stub_bin}:${PATH}" \
            STUB_LOG="$custom_log" \
            STUB_TARGET_COMMIT="$c2" \
            ./scripts/build.sh --native --build-dir "$custom_build" build 2>&1
    )" || rc=$?
    if [[ "$rc" -ne 0 ]]; then
        fail "${label} (--build-dir sync): exited ${rc}: ${out}"
        return 0
    fi
    if [[ ! -f "$custom_log" ]]; then
        fail "${label} (--build-dir sync): stub kas was not invoked for checkout"
        return 0
    fi
    local custom_log_content
    custom_log_content="$(cat "$custom_log")"
    assert_contains "$custom_log_content" "ARGS=checkout" "${label} (--build-dir sync)" || return 0
    assert_contains "$custom_log_content" "YOCTOKIT_DEV=0" "${label} (--build-dir sync)" || return 0
    assert_contains "$custom_log_content" "KAS_BUILD_DIR=${custom_build}" "${label} (--build-dir sync)" || return 0
    assert_contains "$out" "YK_HELPER_MARKER=C2" "${label} (--build-dir sync)" || return 0

    # 6e. YOCTOKIT_DEV=1 without --dev, and --dev with --build-dir, pass matching env to checkout
    local envdev_log="${TMP_ROOT}/stub-kas-envdev.log"
    git -C "${cust}/sources/yoctokit" checkout -q "$c1"
    out=""
    rc=0
    out="$(
        cd "$cust"
        env -u YOCTOKIT_DIR -u KAS_BUILD_DIR -u CI YOCTOKIT_DEV=1 \
            PATH="${stub_bin}:${PATH}" STUB_LOG="$envdev_log" STUB_TARGET_COMMIT="$c2" \
            ./scripts/build.sh --native build 2>&1
    )" || rc=$?
    if [[ "$rc" -ne 0 || ! -f "$envdev_log" ]]; then
        fail "${label} (YOCTOKIT_DEV=1 sync): exited ${rc}: ${out}"
        return 0
    fi
    assert_contains "$(cat "$envdev_log")" "YOCTOKIT_DEV=1" "${label} (YOCTOKIT_DEV=1 sync)" || return 0
    assert_contains "$(cat "$envdev_log")" "KAS_BUILD_DIR=${cust}/build-dev" "${label} (YOCTOKIT_DEV=1 sync)" || return 0

    local devcustom_build="${TMP_ROOT}/dev-custom-build"
    local devcustom_log="${TMP_ROOT}/stub-kas-devcustom.log"
    git -C "${cust}/sources/yoctokit" checkout -q "$c1"
    out=""
    rc=0
    out="$(
        cd "$cust"
        env -u YOCTOKIT_DIR -u YOCTOKIT_DEV -u KAS_BUILD_DIR -u CI \
            PATH="${stub_bin}:${PATH}" STUB_LOG="$devcustom_log" STUB_TARGET_COMMIT="$c2" \
            ./scripts/build.sh --dev --build-dir "$devcustom_build" --native build 2>&1
    )" || rc=$?
    if [[ "$rc" -ne 0 || ! -f "$devcustom_log" ]]; then
        fail "${label} (--dev --build-dir sync): exited ${rc}: ${out}"
        return 0
    fi
    assert_contains "$(cat "$devcustom_log")" "YOCTOKIT_DEV=1" "${label} (--dev --build-dir sync)" || return 0
    assert_contains "$(cat "$devcustom_log")" "KAS_BUILD_DIR=${devcustom_build}" "${label} (--dev --build-dir sync)" || return 0

    # 6f. Composed kas config in --dry-run, with python3/PyYAML unavailable
    git -C "${cust}/sources/yoctokit" checkout -q "$c1"
    local nopy_bin="${TMP_ROOT}/nopy-bin"
    mkdir -p "$nopy_bin" "${TMP_ROOT}/fake-pymod/yaml"
    printf '#!/bin/sh\nexit 127\n' > "${nopy_bin}/python3"
    chmod +x "${nopy_bin}/python3"
    printf 'raise ImportError("masked")\n' > "${TMP_ROOT}/fake-pymod/yaml/__init__.py"
    printf 'header:\n  version: 23\n' > "${cust}/kas/custom.yml"
    out=""
    rc=0
    out="$(
        cd "$cust"
        env -u YOCTOKIT_DIR -u YOCTOKIT_DEV -u KAS_BUILD_DIR -u CI \
            PATH="${nopy_bin}:${PATH}" PYTHONPATH="${TMP_ROOT}/fake-pymod" \
            ./scripts/build.sh --native --dry-run build kas/product.yml:kas/custom.yml 2>&1
    )" || rc=$?
    if [[ "$rc" -ne 0 ]]; then
        fail "${label} (composed dry-run): exited ${rc}: ${out}"
        return 0
    fi
    assert_contains "$out" "pin mismatch" "${label} (composed dry-run)" || return 0
    assert_contains "$out" "$c2" "${label} (composed dry-run)" || return 0
    assert_contains "$out" "checkout kas/product.yml:kas/custom.yml" "${label} (composed dry-run)" || return 0

    cat > "${cust}/kas/custom.yml" <<EOF
header:
  version: 23
overrides:
  repos:
    yoctokit:
      commit: '${c1}'  # pin back to C1
EOF
    out=""
    rc=0
    out="$(
        cd "$cust"
        env -u YOCTOKIT_DIR -u YOCTOKIT_DEV -u KAS_BUILD_DIR -u CI \
            PATH="${nopy_bin}:${PATH}" PYTHONPATH="${TMP_ROOT}/fake-pymod" \
            ./scripts/build.sh --native --dry-run build kas/product.yml:kas/custom.yml 2>&1
    )" || rc=$?
    if [[ "$rc" -ne 0 ]]; then
        fail "${label} (composed override dry-run): exited ${rc}: ${out}"
        return 0
    fi
    assert_not_contains "$out" "pin mismatch" "${label} (composed override dry-run)" || return 0
    if [[ "$(git -C "${cust}/sources/yoctokit" rev-parse HEAD)" != "$c1" ]]; then
        fail "${label} (composed dry-run): sources/yoctokit HEAD mutated"
        return 0
    fi

    # 6g. Flow-style YAML pin, and later custom.yml override beating an earlier product.lock.json
    mv "${cust}/kas/product.lock.yml" "${TMP_ROOT}/product.lock.yml.saved"
    printf "header:\n  version: 23\nrepos: {yoctokit: {commit: '%s'}}\n" "$c2" > "${cust}/kas/custom.yml"
    local case_name
    for case_name in flow flow-overrides flow-multiline json-lock; do
        if [[ "$case_name" == "flow-overrides" ]]; then
            printf "header:\n  version: 23\noverrides: {repos: {yoctokit: {commit: '%s'}}}\n" \
                "$c2" > "${cust}/kas/custom.yml"
        elif [[ "$case_name" == "flow-multiline" ]]; then
            printf "header:\n  version: 23\noverrides: {\n  repos: {\n    yoctokit: {\n      commit: '%s'\n    }\n  }\n}\n" \
                "$c2" > "${cust}/kas/custom.yml"
        elif [[ "$case_name" == "json-lock" ]]; then
            printf '{"header": {"version": 23}, "overrides": {"repos": {"yoctokit": {"commit": "%s"}}}}\n' \
                "$c1" > "${cust}/kas/product.lock.json"
            printf 'header:\n  version: 23\noverrides:\n  repos:\n    yoctokit:\n      commit: %s\n' \
                "$c2" > "${cust}/kas/custom.yml"
        fi
        out=""
        rc=0
        out="$(
            cd "$cust"
            env -u YOCTOKIT_DIR -u YOCTOKIT_DEV -u KAS_BUILD_DIR -u CI \
                PATH="${nopy_bin}:${PATH}" PYTHONPATH="${TMP_ROOT}/fake-pymod" \
                ./scripts/build.sh --native --dry-run build kas/product.yml:kas/custom.yml 2>&1
        )" || rc=$?
        if [[ "$rc" -ne 0 ]]; then
            fail "${label} (${case_name} dry-run): exited ${rc}: ${out}"
            return 0
        fi
        assert_contains "$out" "pinned commit is ${c2}" "${label} (${case_name} dry-run)" || return 0
    done
    rm -f "${cust}/kas/product.lock.json"
    mv "${TMP_ROOT}/product.lock.yml.saved" "${cust}/kas/product.lock.yml"

    # 6d. Dirty sources/yoctokit triggers non-zero refusal before invoking kas
    printf '# local uncommitted change\n' >> "${cust}/sources/yoctokit/scripts/yoctokit-kas.sh"
    local dirty_log="${TMP_ROOT}/stub-kas-dirty.log"
    out=""
    rc=0
    out="$(
        cd "$cust"
        env -u YOCTOKIT_DIR -u YOCTOKIT_DEV -u KAS_BUILD_DIR -u CI \
            PATH="${stub_bin}:${PATH}" \
            STUB_LOG="$dirty_log" \
            STUB_TARGET_COMMIT="$c2" \
            ./scripts/build.sh --native build 2>&1
    )" || rc=$?
    if [[ "$rc" -eq 0 ]]; then
        fail "${label} (dirty refusal): expected non-zero exit for dirty sources/yoctokit"
        return 0
    fi
    if [[ -f "$dirty_log" ]]; then
        fail "${label} (dirty refusal): kas checkout must NOT run when sources/yoctokit is dirty"
        return 0
    fi

    pass "$label"
}

# ---------------------------------------------------------------------------
# 7. Pinned YoctoKit commit is a real implementation commit, and the README
#    quickstart boots the starter image
# ---------------------------------------------------------------------------
test_pin_and_quickstart() {
    local label="starter pin contains implementation and README quickstart"
    local pin
    pin="$(awk '/^[[:space:]]+commit:/ {print $2; exit}' "${STARTER_DIR}/kas/product.yml")"
    local f
    for f in kas/base.yml scripts/yoctokit-kas.sh; do
        if ! git -C "$REPO_ROOT" cat-file -e "${pin}:${f}" 2>/dev/null; then
            fail "${label}: pinned commit ${pin} does not contain ${f}"
            return 0
        fi
    done
    if ! grep -Fq "run-qemu.sh --image starter-image --dev" "${STARTER_DIR}/README.md"; then
        fail "${label}: examples/starter/README.md must invoke run-qemu.sh --image starter-image --dev"
        return 0
    fi
    pass "$label"
}

# ---------------------------------------------------------------------------
# Run all checks
# ---------------------------------------------------------------------------
test_required_files
test_build_sh_lint
test_agents_md
test_starter_hygiene
test_local_yoctokit_dir_and_kas_dump
test_sync_isolation_and_dirty_refusal
test_pin_and_quickstart

printf '\nSummary: %d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
if [[ "$FAIL_COUNT" -gt 0 ]]; then
    exit 1
fi
