#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
YOCTOKIT_KAS="${REPO_ROOT}/scripts/yoctokit-kas.sh"
RUN_QEMU="${REPO_ROOT}/scripts/run-qemu.sh"
GEN_DEV_KEYS="${REPO_ROOT}/scripts/gen-dev-keys.sh"

TMP_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/yoctokit-scripts-test.XXXXXX")"
BG_PIDS=()

cleanup() {
    local pid
    for pid in "${BG_PIDS[@]:-}"; do
        if [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null; then
            kill "$pid" 2>/dev/null || true
            wait "$pid" 2>/dev/null || true
        fi
    done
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

require_executable() {
    local script="$1"
    local label="$2"
    if [[ ! -x "$script" ]]; then
        fail "${label}: script missing or not executable: ${script}"
        return 1
    fi
    return 0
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

make_customer_repo() {
    local dir="$1"
    mkdir -p "${dir}/kas"
    git -C "$dir" init -q
    cat > "${dir}/kas/product.yml" <<'EOF'
header:
  version: 23
  includes:
    - repo: yoctokit
      file: kas/base.yml
    - repo: yoctokit
      file: kas/machines/qemuarm64.yml

repos:
  yoctokit:
    url: https://example.com/yoctokit.git
    branch: main
EOF
    cat > "${dir}/kas/product.lock.yml" <<'EOF'
header:
  version: 23

overrides:
  repos:
    yoctokit:
      commit: "0000000000000000000000000000000000000000"
EOF
}

pick_free_port() {
    python3 - <<'PY'
import socket
with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
    s.bind(("127.0.0.1", 0))
    print(s.getsockname()[1])
PY
}

# ---------------------------------------------------------------------------
# 1. yoctokit-kas.sh: default prod mode (--native --dry-run build kas/product.yml)
# ---------------------------------------------------------------------------
test_default_prod_mode() {
    local label="yoctokit-kas default prod mode"
    require_executable "$YOCTOKIT_KAS" "$label" || return 0

    local cust="${TMP_ROOT}/cust-prod"
    make_customer_repo "$cust"

    local out=""
    local rc=0
    out="$(
        cd "$cust"
        env -u YOCTOKIT_DEV -u YOCTOKIT_DIR -u KAS_BUILD_DIR -u YOCTOKIT_CACHE_DIR -u CI \
            "$YOCTOKIT_KAS" --native --dry-run build kas/product.yml 2>&1
    )" || rc=$?

    if [[ "$rc" -ne 0 ]]; then
        fail "${label}: exited ${rc}: ${out}"
        return 0
    fi

    local line_count
    line_count="$(printf '%s\n' "$out" | wc -l | tr -d ' ')"
    if [[ "$line_count" -ne 1 ]]; then
        fail "${label}: expected single deterministic line, got ${line_count} lines: ${out}"
        return 0
    fi

    assert_contains "$out" "YOCTOKIT_DEV=0" "$label" || return 0
    assert_contains "$out" "KAS_BUILD_DIR=${cust}/build " "$label" || return 0
    assert_contains "$out" "DL_DIR=" "$label" || return 0
    assert_contains "$out" "SSTATE_DIR=" "$label" || return 0
    assert_contains "$out" "BB_HASHSERVE_DB_DIR=" "$label" || return 0
    assert_contains "$out" "KAS_REPO_REF_DIR=" "$label" || return 0
    assert_contains "$out" "kas build kas/product.yml" "$label" || return 0
    assert_not_contains "$out" "KAS_VERSION=" "$label" || return 0
    assert_not_contains "$out" "kas/dev.yml" "$label" || return 0
    pass "$label"
}

# ---------------------------------------------------------------------------
# 2. yoctokit-kas.sh: --dev flag and YOCTOKIT_DEV=1 env var
# ---------------------------------------------------------------------------
test_dev_mode_flag_and_env() {
    local label="yoctokit-kas --dev and YOCTOKIT_DEV=1"
    require_executable "$YOCTOKIT_KAS" "$label" || return 0

    local cust="${TMP_ROOT}/cust-dev"
    make_customer_repo "$cust"

    local out_flag=""
    local rc=0
    out_flag="$(
        cd "$cust"
        env -u YOCTOKIT_DEV -u YOCTOKIT_DIR -u KAS_BUILD_DIR -u CI \
            "$YOCTOKIT_KAS" --dev --native --dry-run build kas/product.yml 2>&1
    )" || rc=$?
    if [[ "$rc" -ne 0 ]]; then
        fail "${label} (--dev): exited ${rc}: ${out_flag}"
        return 0
    fi
    assert_contains "$out_flag" "YOCTOKIT_DEV=1" "${label} (--dev)" || return 0
    assert_contains "$out_flag" "KAS_BUILD_DIR=${cust}/build-dev " "${label} (--dev)" || return 0
    assert_contains "$out_flag" "kas build kas/product.yml" "${label} (--dev)" || return 0
    assert_not_contains "$out_flag" "kas/dev.yml" "${label} (--dev)" || return 0

    local out_env=""
    rc=0
    out_env="$(
        cd "$cust"
        env -u YOCTOKIT_DIR -u KAS_BUILD_DIR -u CI YOCTOKIT_DEV=1 \
            "$YOCTOKIT_KAS" --native --dry-run build kas/product.yml 2>&1
    )" || rc=$?
    if [[ "$rc" -ne 0 ]]; then
        fail "${label} (YOCTOKIT_DEV=1): exited ${rc}: ${out_env}"
        return 0
    fi
    assert_contains "$out_env" "YOCTOKIT_DEV=1" "${label} (YOCTOKIT_DEV=1)" || return 0
    assert_contains "$out_env" "KAS_BUILD_DIR=${cust}/build-dev " "${label} (YOCTOKIT_DEV=1)" || return 0
    assert_contains "$out_env" "kas build kas/product.yml" "${label} (YOCTOKIT_DEV=1)" || return 0
    assert_not_contains "$out_env" "kas/dev.yml" "${label} (YOCTOKIT_DEV=1)" || return 0

    pass "$label"
}

# ---------------------------------------------------------------------------
# 3. yoctokit-kas.sh: explicit --build-dir (prod and --dev)
# ---------------------------------------------------------------------------
test_explicit_build_dir() {
    local label="yoctokit-kas --build-dir"
    require_executable "$YOCTOKIT_KAS" "$label" || return 0

    local cust="${TMP_ROOT}/cust-builddir"
    local custom_build="${TMP_ROOT}/custom-build"
    make_customer_repo "$cust"

    local out=""
    local rc=0
    out="$(
        cd "$cust"
        env -u YOCTOKIT_DEV -u YOCTOKIT_DIR -u KAS_BUILD_DIR -u CI \
            "$YOCTOKIT_KAS" --native --build-dir "$custom_build" --dry-run build kas/product.yml 2>&1
    )" || rc=$?
    if [[ "$rc" -ne 0 ]]; then
        fail "${label} (prod): exited ${rc}: ${out}"
        return 0
    fi
    assert_contains "$out" "KAS_BUILD_DIR=${custom_build} " "${label} (prod)" || return 0

    out=""
    rc=0
    out="$(
        cd "$cust"
        env -u YOCTOKIT_DEV -u YOCTOKIT_DIR -u KAS_BUILD_DIR -u CI \
            "$YOCTOKIT_KAS" --dev --native --build-dir "$custom_build" --dry-run build kas/product.yml 2>&1
    )" || rc=$?
    if [[ "$rc" -ne 0 ]]; then
        fail "${label} (--dev): exited ${rc}: ${out}"
        return 0
    fi
    assert_contains "$out" "YOCTOKIT_DEV=1" "${label} (--dev)" || return 0
    assert_contains "$out" "KAS_BUILD_DIR=${custom_build} " "${label} (--dev)" || return 0

    pass "$label"
}

# ---------------------------------------------------------------------------
# 4. yoctokit-kas.sh: --container sets KAS_IMAGE_VERSION=5.5 (never KAS_VERSION)
# ---------------------------------------------------------------------------
test_container_image_version() {
    local label="yoctokit-kas --container KAS_IMAGE_VERSION=5.5"
    require_executable "$YOCTOKIT_KAS" "$label" || return 0

    local cust="${TMP_ROOT}/cust-container"
    make_customer_repo "$cust"

    local out=""
    local rc=0
    out="$(
        cd "$cust"
        env -u YOCTOKIT_DEV -u YOCTOKIT_DIR -u KAS_BUILD_DIR -u CI \
            "$YOCTOKIT_KAS" --container --dry-run build kas/product.yml 2>&1
    )" || rc=$?
    if [[ "$rc" -ne 0 ]]; then
        fail "${label}: exited ${rc}: ${out}"
        return 0
    fi
    assert_contains "$out" "KAS_IMAGE_VERSION=5.5" "$label" || return 0
    assert_contains "$out" "kas-container" "$label" || return 0
    assert_not_contains "$out" "KAS_VERSION=" "$label" || return 0
    pass "$label"
}

# ---------------------------------------------------------------------------
# 5. yoctokit-kas.sh: unsupported subcommand 'menu' exits non-zero
# ---------------------------------------------------------------------------
test_unsupported_subcommand_menu() {
    local label="yoctokit-kas rejects unsupported subcommand menu"
    require_executable "$YOCTOKIT_KAS" "$label" || return 0

    local cust="${TMP_ROOT}/cust-menu"
    make_customer_repo "$cust"

    local out=""
    local rc=0
    out="$(
        cd "$cust"
        env -u YOCTOKIT_DEV -u YOCTOKIT_DIR -u CI \
            "$YOCTOKIT_KAS" --native --dry-run menu kas/product.yml 2>&1
    )" || rc=$?
    if [[ "$rc" -eq 0 ]]; then
        fail "${label}: expected non-zero exit for 'menu', got 0: ${out}"
        return 0
    fi
    if ! printf '%s' "$out" | grep -qiE 'usage|unsupported|unknown|menu'; then
        fail "${label}: expected clear usage error mentioning unsupported subcommand, got: ${out}"
        return 0
    fi
    pass "$label"
}

# ---------------------------------------------------------------------------
# 6. yoctokit-kas.sh: cache root resolution (XDG_CACHE_HOME and YOCTOKIT_CACHE_DIR)
# ---------------------------------------------------------------------------
test_cache_root_resolution() {
    local label="yoctokit-kas cache root resolution"
    require_executable "$YOCTOKIT_KAS" "$label" || return 0

    local cust="${TMP_ROOT}/cust-cache"
    local xdg_dir="${TMP_ROOT}/xdg-cache"
    local custom_cache="${TMP_ROOT}/custom-cache"
    make_customer_repo "$cust"

    local out=""
    local rc=0
    out="$(
        cd "$cust"
        env -u YOCTOKIT_DEV -u YOCTOKIT_DIR -u YOCTOKIT_CACHE_DIR -u CI XDG_CACHE_HOME="$xdg_dir" \
            "$YOCTOKIT_KAS" --native --dry-run build kas/product.yml 2>&1
    )" || rc=$?
    if [[ "$rc" -ne 0 ]]; then
        fail "${label} (XDG_CACHE_HOME): exited ${rc}: ${out}"
        return 0
    fi
    assert_contains "$out" "DL_DIR=${xdg_dir}/yoctokit/downloads" "${label} (XDG)" || return 0
    assert_contains "$out" "SSTATE_DIR=${xdg_dir}/yoctokit/sstate-cache" "${label} (XDG)" || return 0
    assert_contains "$out" "BB_HASHSERVE_DB_DIR=${xdg_dir}/yoctokit/hashserv" "${label} (XDG)" || return 0
    assert_contains "$out" "KAS_REPO_REF_DIR=${xdg_dir}/yoctokit/git-mirrors" "${label} (XDG)" || return 0

    out=""
    rc=0
    out="$(
        cd "$cust"
        env -u YOCTOKIT_DEV -u YOCTOKIT_DIR -u CI XDG_CACHE_HOME="$xdg_dir" YOCTOKIT_CACHE_DIR="$custom_cache" \
            "$YOCTOKIT_KAS" --native --dry-run build kas/product.yml 2>&1
    )" || rc=$?
    if [[ "$rc" -ne 0 ]]; then
        fail "${label} (YOCTOKIT_CACHE_DIR): exited ${rc}: ${out}"
        return 0
    fi
    assert_contains "$out" "DL_DIR=${custom_cache}/downloads" "${label} (YOCTOKIT_CACHE_DIR)" || return 0
    assert_contains "$out" "SSTATE_DIR=${custom_cache}/sstate-cache" "${label} (YOCTOKIT_CACHE_DIR)" || return 0
    assert_contains "$out" "BB_HASHSERVE_DB_DIR=${custom_cache}/hashserv" "${label} (YOCTOKIT_CACHE_DIR)" || return 0
    assert_contains "$out" "KAS_REPO_REF_DIR=${custom_cache}/git-mirrors" "${label} (YOCTOKIT_CACHE_DIR)" || return 0

    pass "$label"
}

# ---------------------------------------------------------------------------
# 7. yoctokit-kas.sh: CI=true with YOCTOKIT_DIR exits non-zero mentioning CI
# ---------------------------------------------------------------------------
test_ci_refuses_yoctokit_dir() {
    local label="yoctokit-kas CI=true refuses YOCTOKIT_DIR"
    require_executable "$YOCTOKIT_KAS" "$label" || return 0

    local cust="${TMP_ROOT}/cust-ci"
    make_customer_repo "$cust"

    local out=""
    local rc=0
    out="$(
        cd "$cust"
        env -u YOCTOKIT_DEV CI=true YOCTOKIT_DIR="${TMP_ROOT}/fake-yoctokit" \
            "$YOCTOKIT_KAS" --native --dry-run build kas/product.yml 2>&1
    )" || rc=$?
    if [[ "$rc" -eq 0 ]]; then
        fail "${label}: expected non-zero exit when CI=true and YOCTOKIT_DIR is set"
        return 0
    fi
    assert_contains "$out" "CI" "$label" || return 0
    pass "$label"
}

# ---------------------------------------------------------------------------
# 8. yoctokit-kas.sh: container mode refuses YOCTOKIT_DIR with .git worktree file
# ---------------------------------------------------------------------------
test_container_refuses_worktree_yoctokit_dir() {
    local label="yoctokit-kas container refuses worktree YOCTOKIT_DIR"
    require_executable "$YOCTOKIT_KAS" "$label" || return 0

    local cust="${TMP_ROOT}/cust-wt"
    local wt_dir="${TMP_ROOT}/yoctokit-worktree"
    make_customer_repo "$cust"
    mkdir -p "$wt_dir"
    printf 'gitdir: /some/external/path/.git/worktrees/foo\n' > "${wt_dir}/.git"

    local out=""
    local rc=0
    out="$(
        cd "$cust"
        env -u YOCTOKIT_DEV -u CI YOCTOKIT_DIR="$wt_dir" \
            "$YOCTOKIT_KAS" --container --dry-run build kas/product.yml 2>&1
    )" || rc=$?
    if [[ "$rc" -eq 0 ]]; then
        fail "${label}: expected non-zero exit for worktree YOCTOKIT_DIR in container mode"
        return 0
    fi
    if ! printf '%s' "$out" | grep -qi "worktree"; then
        fail "${label}: expected output to explain worktree mounts are unsupported, got: ${out}"
        return 0
    fi
    pass "$label"
}

# ---------------------------------------------------------------------------
# 9. yoctokit-kas.sh: refuses overrides.repos.yoctokit.url with YOCTOKIT_DIR
# ---------------------------------------------------------------------------
test_refuses_overrides_url_with_yoctokit_dir() {
    local label="yoctokit-kas refuses overrides.repos.yoctokit.url with YOCTOKIT_DIR"
    require_executable "$YOCTOKIT_KAS" "$label" || return 0

    local cust="${TMP_ROOT}/cust-override-url"
    make_customer_repo "$cust"
    cat >> "${cust}/kas/product.yml" <<'EOF'

overrides:
  repos:
    yoctokit:
      url: https://override.example.com/yoctokit.git
EOF

    local out=""
    local rc=0
    out="$(
        cd "$cust"
        env -u YOCTOKIT_DEV -u CI YOCTOKIT_DIR="$REPO_ROOT" \
            "$YOCTOKIT_KAS" --native --dry-run build kas/product.yml 2>&1
    )" || rc=$?
    if [[ "$rc" -eq 0 ]]; then
        fail "${label}: expected non-zero exit when overrides.repos.yoctokit.url is set"
        return 0
    fi
    if ! printf '%s' "$out" | grep -qiE 'overrides|url'; then
        fail "${label}: expected diagnostic mentioning overrides/url, got: ${out}"
        return 0
    fi
    pass "$label"
}

# ---------------------------------------------------------------------------
# 10. yoctokit-kas.sh: valid YOCTOKIT_DIR (native, container, external --build-dir)
#     generates .yoctokit/local.yml inside customer repo AND passes REAL kas dump
# ---------------------------------------------------------------------------
test_valid_yoctokit_dir_and_real_kas_dump() {
    local label="yoctokit-kas valid YOCTOKIT_DIR + real KAS 5.5 dump"
    require_executable "$YOCTOKIT_KAS" "$label" || return 0

    # 10a. Native mode + real kas dump
    local cust_native="${TMP_ROOT}/cust-yk-native"
    make_customer_repo "$cust_native"

    local out=""
    local rc=0
    out="$(
        cd "$cust_native"
        env -u YOCTOKIT_DEV -u KAS_BUILD_DIR -u CI YOCTOKIT_DIR="$REPO_ROOT" \
            "$YOCTOKIT_KAS" --native --dry-run build kas/product.yml 2>&1
    )" || rc=$?
    if [[ "$rc" -ne 0 ]]; then
        fail "${label} (native): exited ${rc}: ${out}"
        return 0
    fi
    if [[ ! -f "${cust_native}/.yoctokit/local.yml" ]]; then
        fail "${label} (native): .yoctokit/local.yml not generated inside customer repo"
        return 0
    fi
    assert_contains "$out" "kas/product.yml:.yoctokit/local.yml" "${label} (native)" || return 0

    local dump_json=""
    rc=0
    dump_json="$(
        cd "$cust_native"
        kas dump --skip finish_setup_repos --skip repos_checkout --format json \
            kas/product.yml:.yoctokit/local.yml 2>"${TMP_ROOT}/kas-dump-native.err"
    )" || rc=$?
    if [[ "$rc" -ne 0 ]]; then
        fail "${label} (native real kas dump): kas dump exited ${rc}: $(cat "${TMP_ROOT}/kas-dump-native.err") ${dump_json}"
        return 0
    fi
    if ! python3 - "$dump_json" "$REPO_ROOT" <<'PY'
import json, sys
data = json.loads(sys.argv[1])
expected_path = sys.argv[2]
yk = data.get("repos", {}).get("yoctokit", {})
assert yk.get("path") == expected_path, f"expected repos.yoctokit.path={expected_path!r}, got {yk!r}"
PY
    then
        fail "${label} (native real kas dump): JSON validation failed"
        return 0
    fi

    # 10b. Container mode mounts -v <dir>:/yoctokit:ro
    local cust_container="${TMP_ROOT}/cust-yk-container"
    make_customer_repo "$cust_container"

    local yk_for_container="$REPO_ROOT"
    if [[ -f "${REPO_ROOT}/.git" ]]; then
        # Fallback if tests are executed from a git worktree
        yk_for_container="${TMP_ROOT}/yk-non-wt"
        mkdir -p "${yk_for_container}/.git"
    fi

    out=""
    rc=0
    out="$(
        cd "$cust_container"
        env -u YOCTOKIT_DEV -u KAS_BUILD_DIR -u CI YOCTOKIT_DIR="$yk_for_container" \
            "$YOCTOKIT_KAS" --container --dry-run build kas/product.yml 2>&1
    )" || rc=$?
    if [[ "$rc" -ne 0 ]]; then
        fail "${label} (container): exited ${rc}: ${out}"
        return 0
    fi
    if [[ ! -f "${cust_container}/.yoctokit/local.yml" ]]; then
        fail "${label} (container): .yoctokit/local.yml not generated inside customer repo"
        return 0
    fi
    assert_contains "$out" "-v ${yk_for_container}:/yoctokit:ro" "${label} (container)" || return 0
    assert_contains "$out" "kas/product.yml:.yoctokit/local.yml" "${label} (container)" || return 0

    # 10c. Combined YOCTOKIT_DIR + external --build-dir + real kas dump
    local cust_ext="${TMP_ROOT}/cust-yk-extbuild"
    local ext_build="${TMP_ROOT}/external-build"
    make_customer_repo "$cust_ext"

    out=""
    rc=0
    out="$(
        cd "$cust_ext"
        env -u YOCTOKIT_DEV -u KAS_BUILD_DIR -u CI YOCTOKIT_DIR="$REPO_ROOT" \
            "$YOCTOKIT_KAS" --native --build-dir "$ext_build" --dry-run build kas/product.yml 2>&1
    )" || rc=$?
    if [[ "$rc" -ne 0 ]]; then
        fail "${label} (external --build-dir): exited ${rc}: ${out}"
        return 0
    fi
    if [[ ! -f "${cust_ext}/.yoctokit/local.yml" ]]; then
        fail "${label} (external --build-dir): .yoctokit/local.yml not generated inside customer repo"
        return 0
    fi
    assert_contains "$out" "KAS_BUILD_DIR=${ext_build} " "${label} (external --build-dir)" || return 0
    assert_contains "$out" "kas/product.yml:.yoctokit/local.yml" "${label} (external --build-dir)" || return 0

    dump_json=""
    rc=0
    dump_json="$(
        cd "$cust_ext"
        KAS_BUILD_DIR="$ext_build" kas dump --skip finish_setup_repos --skip repos_checkout --format json \
            kas/product.yml:.yoctokit/local.yml 2>&1
    )" || rc=$?
    if [[ "$rc" -ne 0 ]]; then
        fail "${label} (external --build-dir real kas dump): kas dump exited ${rc}: ${dump_json}"
        return 0
    fi

    pass "$label"
}

# ---------------------------------------------------------------------------
# 11. run-qemu.sh: standard native --dry-run
# ---------------------------------------------------------------------------
test_run_qemu_native_default() {
    local label="run-qemu native default --dry-run"
    require_executable "$RUN_QEMU" "$label" || return 0

    local cust="${TMP_ROOT}/cust-qemu-native"
    make_customer_repo "$cust"

    local out=""
    local rc=0
    out="$(
        cd "$cust"
        env -u YOCTOKIT_DEV -u YOCTOKIT_DIR -u KAS_BUILD_DIR -u CI \
            "$RUN_QEMU" --native --dry-run 2>&1
    )" || rc=$?
    if [[ "$rc" -ne 0 ]]; then
        fail "${label}: exited ${rc}: ${out}"
        return 0
    fi
    assert_contains "$out" "ext4" "$label" || return 0
    assert_contains "$out" "slirp" "$label" || return 0
    assert_contains "$out" "nographic" "$label" || return 0
    assert_contains "$out" "QB_SLIRP_OPT" "$label" || return 0
    assert_contains "$out" "hostfwd=tcp:127.0.0.1:2222-:22" "$label" || return 0
    local netdev_count
    netdev_count="$(grep -o -- '-netdev' <<< "$out" | wc -l | tr -d ' ')"
    if [[ "$netdev_count" -ne 1 ]]; then
        fail "${label}: expected exactly one -netdev (in QB_SLIRP_OPT), got ${netdev_count}: ${out}"
        return 0
    fi
    assert_not_contains "$out" "qemuparams" "$label" || return 0
    assert_not_contains "$out" "snapshot" "$label" || return 0
    pass "$label"
}

# ---------------------------------------------------------------------------
# 12. run-qemu.sh: container --ssh-port --build-dir --dry-run
# ---------------------------------------------------------------------------
test_run_qemu_container_ssh_and_build_dir() {
    local label="run-qemu container --ssh-port and --build-dir"
    require_executable "$RUN_QEMU" "$label" || return 0

    local cust="${TMP_ROOT}/cust-qemu-container"
    local custom_build="${TMP_ROOT}/qemu-custom-build"
    local free_port
    free_port="$(pick_free_port)"
    make_customer_repo "$cust"

    local out=""
    local rc=0
    out="$(
        cd "$cust"
        env -u YOCTOKIT_DEV -u YOCTOKIT_DIR -u KAS_BUILD_DIR -u CI \
            "$RUN_QEMU" --container --ssh-port "$free_port" --build-dir "$custom_build" --dry-run 2>&1
    )" || rc=$?
    if [[ "$rc" -ne 0 ]]; then
        fail "${label}: exited ${rc}: ${out}"
        return 0
    fi
    assert_contains "$out" "KAS_BUILD_DIR=${custom_build} " "$label" || return 0
    assert_contains "$out" "KAS_IMAGE_VERSION=5.5" "$label" || return 0
    assert_contains "$out" "--runtime-args" "$label" || return 0
    assert_contains "$out" "-p 127.0.0.1:${free_port}:${free_port}" "$label" || return 0
    assert_contains "$out" "QB_SLIRP_OPT" "$label" || return 0
    assert_contains "$out" "hostfwd=tcp::${free_port}-:22" "$label" || return 0
    pass "$label"
}

# ---------------------------------------------------------------------------
# 13. run-qemu.sh: container busy-port pre-check exits non-zero when port bound
# ---------------------------------------------------------------------------
test_run_qemu_container_busy_port() {
    local label="run-qemu container busy-port check"
    require_executable "$RUN_QEMU" "$label" || return 0

    local cust="${TMP_ROOT}/cust-qemu-busy"
    local port_file="${TMP_ROOT}/busy-port.txt"
    make_customer_repo "$cust"

    python3 - "$port_file" <<'PY' &
import socket, sys, time
s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(("127.0.0.1", 0))
s.listen(1)
port = s.getsockname()[1]
with open(sys.argv[1], "w", encoding="utf-8") as fh:
    fh.write(str(port))
try:
    time.sleep(60)
finally:
    s.close()
PY
    local listener_pid=$!
    BG_PIDS+=("$listener_pid")

    local waited=0
    while [[ ! -s "$port_file" && "$waited" -lt 50 ]]; do
        sleep 0.1
        waited=$((waited + 1))
    done
    if [[ ! -s "$port_file" ]]; then
        fail "${label}: failed to start test TCP listener"
        return 0
    fi
    local busy_port
    busy_port="$(cat "$port_file")"

    local out=""
    local rc=0
    out="$(
        cd "$cust"
        env -u YOCTOKIT_DEV -u YOCTOKIT_DIR -u KAS_BUILD_DIR -u CI \
            "$RUN_QEMU" --container --ssh-port "$busy_port" --dry-run 2>&1
    )" || rc=$?

    kill "$listener_pid" 2>/dev/null || true
    wait "$listener_pid" 2>/dev/null || true

    if [[ "$rc" -eq 0 ]]; then
        fail "${label}: expected non-zero exit when 127.0.0.1:${busy_port} is bound, got 0: ${out}"
        return 0
    fi
    if ! printf '%s' "$out" | grep -qiE 'port|busy|in use|already'; then
        fail "${label}: expected busy-port error message, got: ${out}"
        return 0
    fi
    pass "$label"
}

# ---------------------------------------------------------------------------
# 14. run-qemu.sh: --machine qemux86-64 --ovmf --data-disk --headless --native --dry-run
# ---------------------------------------------------------------------------
test_run_qemu_ovmf_and_data_disk() {
    local label="run-qemu --machine qemux86-64 --ovmf --data-disk --headless"
    require_executable "$RUN_QEMU" "$label" || return 0

    local cust="${TMP_ROOT}/cust-qemu-ovmf"
    local data_disk="${TMP_ROOT}/data.img"
    make_customer_repo "$cust"
    : > "$data_disk"

    local out=""
    local rc=0
    out="$(
        cd "$cust"
        env -u YOCTOKIT_DEV -u YOCTOKIT_DIR -u KAS_BUILD_DIR -u CI \
            "$RUN_QEMU" --machine qemux86-64 --ovmf --data-disk "$data_disk" --headless --native --dry-run 2>&1
    )" || rc=$?
    if [[ "$rc" -ne 0 ]]; then
        fail "${label}: exited ${rc}: ${out}"
        return 0
    fi
    assert_contains "$out" "qemux86-64" "$label" || return 0
    assert_contains "$out" "wic" "$label" || return 0
    assert_contains "$out" "ovmf" "$label" || return 0
    assert_contains "$out" "slirp" "$label" || return 0
    assert_contains "$out" "nographic" "$label" || return 0
    assert_contains "$out" "$data_disk" "$label" || return 0
    assert_not_contains "$out" "ext4" "$label" || return 0
    pass "$label"
}

test_run_qemu_wic_and_ovmf_conflict() {
    local label="run-qemu --machine qemuarm64 --wic"
    require_executable "$RUN_QEMU" "$label" || return 0

    local cust="${TMP_ROOT}/cust-qemu-wic"
    make_customer_repo "$cust"

    local out=""
    local rc=0
    out="$(
        cd "$cust"
        env -u YOCTOKIT_DEV -u YOCTOKIT_DIR -u KAS_BUILD_DIR -u CI \
            "$RUN_QEMU" --machine qemuarm64 --wic --native --dry-run 2>&1
    )" || rc=$?
    if [[ "$rc" -ne 0 ]]; then
        fail "${label}: exited ${rc}: ${out}"
        return 0
    fi
    assert_contains "$out" "qemuarm64" "$label" || return 0
    assert_contains "$out" "wic" "$label" || return 0
    assert_contains "$out" "slirp" "$label" || return 0
    assert_contains "$out" "nographic" "$label" || return 0
    assert_not_contains "$out" "ovmf" "$label" || return 0
    assert_not_contains "$out" "ext4" "$label" || return 0

    rc=0
    out="$(
        cd "$cust"
        env -u YOCTOKIT_DEV -u YOCTOKIT_DIR -u KAS_BUILD_DIR -u CI \
            "$RUN_QEMU" --machine qemuarm64 --wic --ovmf --native --dry-run 2>&1
    )" || rc=$?
    if [[ "$rc" -eq 0 ]]; then
        fail "${label}: --wic --ovmf unexpectedly succeeded: ${out}"
        return 0
    fi
    assert_contains "$out" "--wic" "$label" || return 0
    assert_contains "$out" "--ovmf" "$label" || return 0
    pass "$label"
}

# ---------------------------------------------------------------------------
# 15. run-qemu.sh: --snapshot passes snapshot to runqemu
# ---------------------------------------------------------------------------
test_run_qemu_snapshot() {
    local label="run-qemu --snapshot"
    require_executable "$RUN_QEMU" "$label" || return 0

    local cust="${TMP_ROOT}/cust-qemu-snap"
    make_customer_repo "$cust"

    local out=""
    local rc=0
    out="$(
        cd "$cust"
        env -u YOCTOKIT_DEV -u YOCTOKIT_DIR -u KAS_BUILD_DIR -u CI \
            "$RUN_QEMU" --native --snapshot --dry-run 2>&1
    )" || rc=$?
    if [[ "$rc" -ne 0 ]]; then
        fail "${label}: exited ${rc}: ${out}"
        return 0
    fi
    assert_contains "$out" "snapshot" "$label" || return 0
    pass "$label"
}

# ---------------------------------------------------------------------------
# 16. gen-dev-keys.sh: creates key/cert/keyring, subject check, --force behavior
# ---------------------------------------------------------------------------
test_gen_dev_keys() {
    local label="gen-dev-keys creates keys, checks subject, respects --force"
    require_executable "$GEN_DEV_KEYS" "$label" || return 0

    local keys_dir="${TMP_ROOT}/dev-keys"

    local out=""
    local rc=0
    out="$("$GEN_DEV_KEYS" --out-dir "$keys_dir" 2>&1)" || rc=$?
    if [[ "$rc" -ne 0 ]]; then
        fail "${label} (initial run): exited ${rc}: ${out}"
        return 0
    fi

    local f
    for f in dev-key.pem dev-cert.pem dev-keyring.pem; do
        if [[ ! -s "${keys_dir}/${f}" ]]; then
            fail "${label}: expected non-empty ${keys_dir}/${f}"
            return 0
        fi
    done

    local subj=""
    subj="$(openssl x509 -in "${keys_dir}/dev-cert.pem" -noout -subject 2>&1)" || {
        fail "${label}: openssl x509 failed on dev-cert.pem: ${subj}"
        return 0
    }
    assert_contains "$subj" "YoctoKit-UNOFFICIAL-DEV" "${label} (subject)" || return 0

    local cert_hash_before
    cert_hash_before="$(sha256sum "${keys_dir}/dev-cert.pem" | awk '{print $1}')"

    # Re-run without --force must exit non-zero and not overwrite
    out=""
    rc=0
    out="$("$GEN_DEV_KEYS" --out-dir "$keys_dir" 2>&1)" || rc=$?
    if [[ "$rc" -eq 0 ]]; then
        fail "${label} (overwrite guard): expected non-zero exit without --force"
        return 0
    fi
    local cert_hash_after_refuse
    cert_hash_after_refuse="$(sha256sum "${keys_dir}/dev-cert.pem" | awk '{print $1}')"
    if [[ "$cert_hash_before" != "$cert_hash_after_refuse" ]]; then
        fail "${label} (overwrite guard): dev-cert.pem was modified despite missing --force"
        return 0
    fi

    # Re-run with --force must succeed and regenerate
    out=""
    rc=0
    out="$("$GEN_DEV_KEYS" --out-dir "$keys_dir" --force 2>&1)" || rc=$?
    if [[ "$rc" -ne 0 ]]; then
        fail "${label} (--force): exited ${rc}: ${out}"
        return 0
    fi
    subj="$(openssl x509 -in "${keys_dir}/dev-cert.pem" -noout -subject 2>&1)" || {
        fail "${label} (--force): openssl x509 failed after regeneration: ${subj}"
        return 0
    }
    assert_contains "$subj" "YoctoKit-UNOFFICIAL-DEV" "${label} (--force subject)" || return 0

    pass "$label"
}

# ---------------------------------------------------------------------------
# 17. yoctokit-kas.sh: url override in an included config is rejected
# ---------------------------------------------------------------------------
test_included_override_url_rejected() {
    local label="yoctokit-kas rejects included overrides.repos.yoctokit.url"
    require_executable "$YOCTOKIT_KAS" "$label" || return 0

    local cust="${TMP_ROOT}/cust-included-override"
    make_customer_repo "$cust"
    python3 - "${cust}/kas/product.yml" <<'PY'
import sys, yaml
p = sys.argv[1]
d = yaml.safe_load(open(p))
d["header"]["includes"].append("kas/extra.yml")
yaml.safe_dump(d, open(p, "w"), sort_keys=False)
PY
    cat > "${cust}/kas/extra.yml" <<'EOF'
header:
  version: 23

overrides:
  repos:
    yoctokit:
      url: https://override.example.com/yoctokit.git
EOF

    local out=""
    local rc=0
    out="$(
        cd "$cust"
        env -u YOCTOKIT_DEV -u CI YOCTOKIT_DIR="$REPO_ROOT" \
            "$YOCTOKIT_KAS" --native --dry-run build kas/product.yml 2>&1
    )" || rc=$?
    if [[ "$rc" -eq 0 ]]; then
        fail "${label}: expected non-zero exit, got 0: ${out}"
        return 0
    fi
    assert_contains "$out" "extra.yml" "$label" || return 0
    pass "$label"
}

# ---------------------------------------------------------------------------
# 18. yoctokit-kas.sh: generated overlay is ignored by git without root rules
# ---------------------------------------------------------------------------
test_overlay_is_gitignored() {
    local label="yoctokit-kas overlay is gitignored"
    require_executable "$YOCTOKIT_KAS" "$label" || return 0

    local cust="${TMP_ROOT}/cust-ignore"
    make_customer_repo "$cust"
    git -C "$cust" add kas
    git -C "$cust" -c user.name=t -c user.email=t@t commit -qm init

    local out=""
    local rc=0
    out="$(
        cd "$cust"
        env -u YOCTOKIT_DEV -u CI YOCTOKIT_DIR="$REPO_ROOT" \
            "$YOCTOKIT_KAS" --native --dry-run build kas/product.yml 2>&1
    )" || rc=$?
    if [[ "$rc" -ne 0 ]]; then
        fail "${label}: exited ${rc}: ${out}"
        return 0
    fi
    if [[ -e "${cust}/.gitignore" ]]; then
        fail "${label}: root .gitignore must not be created"
        return 0
    fi
    if ! git -C "$cust" check-ignore -q .yoctokit/local.yml; then
        fail "${label}: .yoctokit/local.yml is not ignored"
        return 0
    fi
    local status
    status="$(git -C "$cust" status --porcelain)"
    if [[ -n "$status" ]]; then
        fail "${label}: expected clean git status, got: ${status}"
        return 0
    fi
    pass "$label"
}

# ---------------------------------------------------------------------------
# 19. Special-character paths: YAML-safe overlay, fail-fast mounts/data disks
# ---------------------------------------------------------------------------
test_special_char_paths() {
    local label="special-character paths"
    require_executable "$YOCTOKIT_KAS" "$label" || return 0
    require_executable "$RUN_QEMU" "$label" || return 0

    local weird="${TMP_ROOT}/dir with space : # comment"
    mkdir -p "$weird"
    cp -r "${REPO_ROOT}/kas" "$weird/"

    local cust="${TMP_ROOT}/cust-weird"
    make_customer_repo "$cust"

    local out=""
    local rc=0
    out="$(
        cd "$cust"
        env -u YOCTOKIT_DEV -u CI YOCTOKIT_DIR="$weird" \
            "$YOCTOKIT_KAS" --native --dry-run build kas/product.yml 2>&1
    )" || rc=$?
    if [[ "$rc" -ne 0 ]]; then
        fail "${label} (native YAML): exited ${rc}: ${out}"
        return 0
    fi
    if ! python3 - "${cust}/.yoctokit/local.yml" "$weird" <<'PY'
import sys, yaml
d = yaml.safe_load(open(sys.argv[1]))
assert d["repos"]["yoctokit"]["path"] == sys.argv[2], d
PY
    then
        fail "${label} (native YAML): path did not round-trip"
        return 0
    fi
    local dump_err="${TMP_ROOT}/kas-dump-weird.err"
    rc=0
    (
        cd "$cust"
        kas dump --skip finish_setup_repos --skip repos_checkout --format json \
            kas/product.yml:.yoctokit/local.yml >/dev/null 2>"$dump_err"
    ) || rc=$?
    if [[ "$rc" -ne 0 ]]; then
        fail "${label} (native real kas dump): exited ${rc}: $(cat "$dump_err")"
        return 0
    fi

    local spaced="${TMP_ROOT}/yk with space"
    local coloned="${TMP_ROOT}/yk:colon"
    mkdir -p "$spaced/.git" "$coloned/.git"
    local d
    for d in "$spaced" "$coloned"; do
        rc=0
        out="$(
            cd "$cust"
            env -u YOCTOKIT_DEV -u CI YOCTOKIT_DIR="$d" \
                "$YOCTOKIT_KAS" --container --dry-run build kas/product.yml 2>&1
        )" || rc=$?
        if [[ "$rc" -eq 0 ]]; then
            fail "${label} (container mount '${d}'): expected failure, got: ${out}"
            return 0
        fi
        assert_contains "$out" "whitespace or ':'" "${label} (container mount)" || return 0
    done

    local disk
    for disk in "${TMP_ROOT}/data disk.img" "${TMP_ROOT}/data,disk.img" \
        "${TMP_ROOT}/data'disk.img" "${TMP_ROOT}/data\"disk.img" "${TMP_ROOT}/data\\disk.img"; do
        : > "$disk"
        rc=0
        out="$(
            cd "$cust"
            env -u YOCTOKIT_DEV -u YOCTOKIT_DIR -u CI \
                "$RUN_QEMU" --native --data-disk "$disk" --dry-run 2>&1
        )" || rc=$?
        if [[ "$rc" -eq 0 ]]; then
            fail "${label} (data disk '${disk}'): expected failure, got: ${out}"
            return 0
        fi
        assert_contains "$out" "data disk path" "${label} (data disk)" || return 0
    done

    pass "$label"
}

# ---------------------------------------------------------------------------
# 20. yoctokit-kas.sh: local repo dict include and .lock.yaml sibling overrides
# ---------------------------------------------------------------------------
test_repo_include_and_yaml_lock_override_rejected() {
    local label="yoctokit-kas rejects repo-include and .lock.yaml url overrides"
    require_executable "$YOCTOKIT_KAS" "$label" || return 0

    local override_yaml='header:
  version: 23

overrides:
  repos:
    yoctokit:
      url: https://override.example.com/yoctokit.git
'
    local cust="${TMP_ROOT}/cust-repo-include"
    make_customer_repo "$cust"
    mkdir -p "${cust}/common"
    printf '%s' "$override_yaml" > "${cust}/common/extra.yml"
    python3 - "${cust}/kas/product.yml" <<'PY'
import sys, yaml
p = sys.argv[1]
d = yaml.safe_load(open(p))
d["header"]["includes"].append({"repo": "common", "file": "extra.yml"})
d["repos"]["common"] = {"path": "common"}
yaml.safe_dump(d, open(p, "w"), sort_keys=False)
PY

    local out=""
    local rc=0
    out="$(
        cd "$cust"
        env -u YOCTOKIT_DEV -u CI YOCTOKIT_DIR="$REPO_ROOT" \
            "$YOCTOKIT_KAS" --native --dry-run build kas/product.yml 2>&1
    )" || rc=$?
    if [[ "$rc" -eq 0 ]]; then
        fail "${label} (repo include): expected non-zero exit, got 0: ${out}"
        return 0
    fi
    assert_contains "$out" "common/extra.yml" "${label} (repo include)" || return 0

    local cust2="${TMP_ROOT}/cust-yaml-lock"
    make_customer_repo "$cust2"
    mv "${cust2}/kas/product.yml" "${cust2}/kas/product.yaml"
    rm -f "${cust2}/kas/product.lock.yml"
    printf '%s' "$override_yaml" > "${cust2}/kas/product.lock.yaml"

    rc=0
    out="$(
        cd "$cust2"
        env -u YOCTOKIT_DEV -u CI YOCTOKIT_DIR="$REPO_ROOT" \
            "$YOCTOKIT_KAS" --native --dry-run build kas/product.yaml 2>&1
    )" || rc=$?
    if [[ "$rc" -eq 0 ]]; then
        fail "${label} (.lock.yaml): expected non-zero exit, got 0: ${out}"
        return 0
    fi
    assert_contains "$out" "product.lock.yaml" "${label} (.lock.yaml)" || return 0
    pass "$label"
}

# ---------------------------------------------------------------------------
# 21. yoctokit-kas.sh: existing .yoctokit/.gitignore rules are preserved
# ---------------------------------------------------------------------------
test_existing_overlay_gitignore_preserved() {
    local label="yoctokit-kas preserves existing .yoctokit/.gitignore"
    require_executable "$YOCTOKIT_KAS" "$label" || return 0

    local cust="${TMP_ROOT}/cust-ignore-existing"
    make_customer_repo "$cust"
    mkdir -p "${cust}/.yoctokit"
    printf '# custom\nfoo.tmp\n' > "${cust}/.yoctokit/.gitignore"

    local out=""
    local rc=0
    out="$(
        cd "$cust"
        env -u YOCTOKIT_DEV -u CI YOCTOKIT_DIR="$REPO_ROOT" \
            "$YOCTOKIT_KAS" --native --dry-run build kas/product.yml 2>&1
    )" || rc=$?
    if [[ "$rc" -ne 0 ]]; then
        fail "${label}: exited ${rc}: ${out}"
        return 0
    fi
    local content
    content="$(cat "${cust}/.yoctokit/.gitignore")"
    assert_contains "$content" "# custom" "$label" || return 0
    assert_contains "$content" "foo.tmp" "$label" || return 0
    if ! git -C "$cust" check-ignore -q .yoctokit/local.yml; then
        fail "${label}: .yoctokit/local.yml is not ignored"
        return 0
    fi
    pass "$label"
}

# ---------------------------------------------------------------------------
# 22. yoctokit-kas.sh: negated rule in existing .yoctokit/.gitignore is overridden
# ---------------------------------------------------------------------------
test_negated_overlay_gitignore_fixed() {
    local label="yoctokit-kas handles negated .yoctokit/.gitignore rule"
    require_executable "$YOCTOKIT_KAS" "$label" || return 0

    local cust="${TMP_ROOT}/cust-ignore-negated"
    make_customer_repo "$cust"
    mkdir -p "${cust}/.yoctokit"
    printf '*\n!local.yml\n' > "${cust}/.yoctokit/.gitignore"

    local out=""
    local rc=0
    out="$(
        cd "$cust"
        env -u YOCTOKIT_DEV -u CI YOCTOKIT_DIR="$REPO_ROOT" \
            "$YOCTOKIT_KAS" --native --dry-run build kas/product.yml 2>&1
    )" || rc=$?
    if [[ "$rc" -ne 0 ]]; then
        fail "${label}: exited ${rc}: ${out}"
        return 0
    fi
    if ! grep -qx '\*' "${cust}/.yoctokit/.gitignore" ||
        ! grep -qx '!local.yml' "${cust}/.yoctokit/.gitignore"; then
        fail "${label}: original rules not preserved: $(cat "${cust}/.yoctokit/.gitignore")"
        return 0
    fi
    if ! git -C "$cust" check-ignore -q .yoctokit/local.yml; then
        fail "${label}: .yoctokit/local.yml is not ignored"
        return 0
    fi
    pass "$label"
}

# ---------------------------------------------------------------------------
# Run all tests
# ---------------------------------------------------------------------------
# ---------------------------------------------------------------------------
# Container mode forwards YOCTOKIT_DEV; real runs pre-create cache dirs
# ---------------------------------------------------------------------------
test_container_forwards_dev_and_creates_cache() {
    local label="yoctokit-kas container YOCTOKIT_DEV forwarding + cache dirs"
    require_executable "$YOCTOKIT_KAS" "$label" || return 0

    local cust="${TMP_ROOT}/cust-container-dev"
    make_customer_repo "$cust"
    local cache="${TMP_ROOT}/cache-container-dev"
    local out="" rc=0

    out="$(cd "$cust" && env -u YOCTOKIT_DEV -u YOCTOKIT_DIR -u KAS_BUILD_DIR -u CI \
        YOCTOKIT_CACHE_DIR="$cache" "$YOCTOKIT_KAS" --container --dev --dry-run build kas/product.yml 2>&1)" || rc=$?
    [[ "$rc" -eq 0 ]] || { fail "${label} (dev): exited ${rc}: ${out}"; return 0; }
    assert_contains "$out" "-e YOCTOKIT_DEV=1" "${label} (dev)" || return 0

    out="$(cd "$cust" && env -u YOCTOKIT_DEV -u YOCTOKIT_DIR -u KAS_BUILD_DIR -u CI \
        YOCTOKIT_CACHE_DIR="$cache" "$YOCTOKIT_KAS" --container --dry-run build kas/product.yml 2>&1)" || rc=$?
    [[ "$rc" -eq 0 ]] || { fail "${label} (prod): exited ${rc}: ${out}"; return 0; }
    assert_contains "$out" "-e YOCTOKIT_DEV=0" "${label} (prod)" || return 0
    if [[ -e "$cache" ]]; then
        fail "${label}: --dry-run created cache dir ${cache}"
        return 0
    fi

    local stub="${TMP_ROOT}/stub-kas-container"
    mkdir -p "$stub"
    cat >"${stub}/kas-container" <<'STUB'
#!/usr/bin/env bash
[[ -d "$KAS_REPO_REF_DIR" ]] || { echo "missing KAS_REPO_REF_DIR" >&2; exit 3; }
echo "stub-ok $*"
STUB
    chmod +x "${stub}/kas-container"
    rc=0
    out="$(cd "$cust" && env -u YOCTOKIT_DEV -u YOCTOKIT_DIR -u KAS_BUILD_DIR -u CI \
        PATH="${stub}:$PATH" YOCTOKIT_CACHE_DIR="$cache" "$YOCTOKIT_KAS" --container build kas/product.yml 2>&1)" || rc=$?
    [[ "$rc" -eq 0 ]] || { fail "${label} (stub): exited ${rc}: ${out}"; return 0; }
    assert_contains "$out" "stub-ok" "${label} (stub)" || return 0
    local d
    for d in downloads sstate-cache hashserv git-mirrors; do
        [[ -d "${cache}/${d}" ]] || { fail "${label}: ${cache}/${d} not created"; return 0; }
    done
    pass "$label"
}

test_merge_uboot_env() {
    local label="merge-uboot-env.sh preserves defaults and overrides RAUC keys"
    local uboot_files="${REPO_ROOT}/meta-yoctokit/dynamic-layers/rauc/recipes-bsp/u-boot/files"
    local merge_script="${uboot_files}/merge-uboot-env.sh"
    local overrides="${uboot_files}/uboot-initial-env.txt"
    local work="${TMP_ROOT}/merge-uboot-env"
    mkdir -p "$work"

    cat >"${work}/defaults.txt" <<'EOF'
bootcmd=run distro_bootcmd
kernel_addr_r=0x40400000
BOOT_ORDER=B A
BOOT_A_LEFT=0
BOOT_B_LEFT=7
fdt_addr=0x40000000
EOF

    local out="" rc=0
    out="$(bash "$merge_script" "${work}/defaults.txt" "$overrides" "${work}/merged.txt" 2>&1)" || rc=$?
    if [[ "$rc" -ne 0 ]]; then
        fail "${label}: exited ${rc}: ${out}"
        return 0
    fi

    local merged
    merged="$(cat "${work}/merged.txt")"
    assert_contains "$merged" "bootcmd=run distro_bootcmd" "$label" || return 0
    assert_contains "$merged" "kernel_addr_r=0x40400000" "$label" || return 0
    assert_contains "$merged" "fdt_addr=0x40000000" "$label" || return 0
    assert_contains "$merged" "BOOT_ORDER=A B" "$label" || return 0
    assert_contains "$merged" "BOOT_A_LEFT=3" "$label" || return 0
    assert_contains "$merged" "BOOT_B_LEFT=0" "$label" || return 0

    local dupes
    dupes="$(awk -F= '/=/ { count[$1]++ } END { for (k in count) if (count[k] > 1) print k }' "${work}/merged.txt")"
    if [[ -n "$dupes" ]]; then
        fail "${label}: duplicate keys in merged env: ${dupes}"
        return 0
    fi

    : >"${work}/empty.txt"
    if bash "$merge_script" "${work}/missing.txt" "$overrides" "${work}/out.txt" >/dev/null 2>&1 \
        || bash "$merge_script" "${work}/empty.txt" "$overrides" "${work}/out.txt" >/dev/null 2>&1; then
        fail "${label}: expected missing or empty defaults file to fail"
        return 0
    fi

    pass "$label"
}


test_default_prod_mode
test_dev_mode_flag_and_env
test_explicit_build_dir
test_container_image_version
test_unsupported_subcommand_menu
test_cache_root_resolution
test_ci_refuses_yoctokit_dir
test_container_refuses_worktree_yoctokit_dir
test_refuses_overrides_url_with_yoctokit_dir
test_valid_yoctokit_dir_and_real_kas_dump
test_run_qemu_native_default
test_run_qemu_container_ssh_and_build_dir
test_run_qemu_container_busy_port
test_run_qemu_ovmf_and_data_disk
test_run_qemu_wic_and_ovmf_conflict
test_run_qemu_snapshot
test_gen_dev_keys
test_included_override_url_rejected
test_overlay_is_gitignored
test_special_char_paths
test_repo_include_and_yaml_lock_override_rejected
test_existing_overlay_gitignore_preserved
test_negated_overlay_gitignore_fixed
test_container_forwards_dev_and_creates_cache
test_merge_uboot_env

printf '\nSummary: %d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
if [[ "$FAIL_COUNT" -ne 0 ]]; then
    exit 1
fi
