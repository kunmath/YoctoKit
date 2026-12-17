#!/usr/bin/env bash
# Bootstrap shim: sync sources/yoctokit to the pinned commit, then hand off
# to the YoctoKit helper (sources/yoctokit/scripts/yoctokit-kas.sh).
set -euo pipefail

export KAS_IMAGE_VERSION="5.5"

die() {
    printf 'build.sh: error: %s\n' "$*" >&2
    exit 1
}

# Print "<base> <override>" yoctokit commits found in one kas file
# (block/flow YAML or JSON; "-" when unset). Plain awk, no Python needed.
file_pins() {
    awk '
        function rec(k, v,   p, i) {
            if (v == "" || v == "null" || v == "~") return
            p = pre; for (i = 1; i <= fd; i++) if (fk[i] != "") p = (p == "" ? "" : p ".") fk[i]
            p = (p == "" ? "" : p ".") k
            if (p == "repos.yoctokit.commit") base = v
            if (p == "overrides.repos.yoctokit.commit") ovr = v
        }
        function flow(str,   c, n, t, q) {
            while (length(str) > 0) {
                c = substr(str, 1, 1)
                if (c ~ /[ \t]/) { str = substr(str, 2); continue }
                if (c == "#") return
                if (c == "{" || c == "[") { fk[++fd] = (c == "[" ? "#" : key); key = ""; hk = 0; str = substr(str, 2); continue }
                if (c == "}" || c == "]") { fd--; key = ""; hk = 0; str = substr(str, 2); continue }
                if (c == ",") { key = ""; hk = 0; str = substr(str, 2); continue }
                if (c == ":") { key = tok; hk = 1; str = substr(str, 2); continue }
                if (c == "\"" || c == "\047") {
                    q = c; str = substr(str, 2); n = index(str, q)
                    if (n == 0) n = length(str) + 1
                    t = substr(str, 1, n - 1); str = substr(str, n + 1)
                } else {
                    t = ""
                    while (length(str) > 0) {
                        c = substr(str, 1, 1)
                        if (c ~ /[,{}\[\]]/ || (c == ":" && substr(str, 2, 1) ~ /^([ \t{"\047]|)$/)) break
                        t = t c; str = substr(str, 2)
                    }
                    sub(/[ \t]+$/, "", t)
                }
                if (hk) { rec(key, t); hk = 0 } else tok = t
            }
        }
        fd > 0 { flow($0); next }
        /^[[:space:]]*(#|$)/ { next }
        /^[[:space:]]*[{\[]/ { pre = ""; flow($0); next }
        {
            match($0, /^ */); ind = RLENGTH
            rest = substr($0, ind + 1); sub(/^- /, "", rest)
            if (rest !~ /^["\047]?[A-Za-z0-9_.-]+["\047]?:/) next
            k = rest; sub(/:.*/, "", k); gsub(/["\047]/, "", k)
            val = rest; sub(/^[^:]*:[[:space:]]*/, "", val)
            while (depth > 0 && ind <= inds[depth]) depth--
            pre = ""; for (i = 1; i <= depth; i++) pre = (pre == "" ? "" : pre ".") keys[i]
            if (val ~ /^[{\[]/) { key = k; hk = 0; flow(val); next }
            depth++; inds[depth] = ind; keys[depth] = k
            sub(/[[:space:]]+#.*/, "", val); gsub(/^["\047]|["\047][[:space:]]*$/, "", val)
            rec(k, val)
        }
        END { print (base == "" ? "-" : base), (ovr == "" ? "-" : ovr) }
    ' "$1"
}

# Effective pin: last override, else last base, in composition order.
read_pin() {
    local f b o base="" ovr=""
    for f in "$@"; do
        read -r b o < <(file_pins "$f")
        [[ "$b" != "-" ]] && base="$b"
        [[ "$o" != "-" ]] && ovr="$o"
    done
    printf '%s\n' "${ovr:-$base}"
}

cd "$(dirname "${BASH_SOURCE[0]}")/.."

if [[ -n "${YOCTOKIT_DIR:-}" ]]; then
    if [[ "${CI:-}" == "true" || "${CI:-}" == "1" ]]; then
        die "YOCTOKIT_DIR is refused when CI is set; CI must build the pinned YoctoKit commit"
    fi
    [[ -f "$YOCTOKIT_DIR/scripts/yoctokit-kas.sh" ]] || die "$YOCTOKIT_DIR/scripts/yoctokit-kas.sh not found"
    exec "$YOCTOKIT_DIR/scripts/yoctokit-kas.sh" "$@"
fi

helper="sources/yoctokit/scripts/yoctokit-kas.sh"
if [[ -d sources/yoctokit ]] && [[ -n "$(git -C sources/yoctokit status --porcelain)" ]]; then
    die "sources/yoctokit has local changes; never edit files under sources/. Discard them (git -C sources/yoctokit stash) or develop YoctoKit in a separate clone via YOCTOKIT_DIR=<path>"
fi

dev_mode=0
[[ "${YOCTOKIT_DEV:-0}" == "1" ]] && dev_mode=1
runner="${YOCTOKIT_RUNNER:-}"
build_dir=""
dry_run=0
kas_file=""
positional=0
args=("$@")
while [[ $# -gt 0 ]]; do
    case "$1" in
        --dev) dev_mode=1 ;;
        --native) runner="native" ;;
        --container) runner="container" ;;
        --dry-run) dry_run=1 ;;
        --build-dir)
            [[ $# -ge 2 ]] || die "--build-dir requires an argument"
            build_dir="$2"
            shift
            ;;
        --runtime-args) shift ;;
        --) break ;;
        -*) ;;
        *)
            positional=$((positional + 1))
            [[ $positional -eq 2 ]] && kas_file="$1"
            ;;
    esac
    shift
done
kas_file="${kas_file:-kas/product.yml}"
if [[ -z "$build_dir" ]]; then
    build_dir="$PWD/build"
    [[ $dev_mode -eq 1 ]] && build_dir="$PWD/build-dev"
fi
if [[ -z "$runner" ]]; then
    runner="native"
    if command -v kas-container >/dev/null 2>&1 &&
        { command -v docker >/dev/null 2>&1 || command -v podman >/dev/null 2>&1; }; then
        runner="container"
    fi
fi
kas_cmd="kas"
[[ "$runner" == "container" ]] && kas_cmd="kas-container"
cache_root="${YOCTOKIT_CACHE_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/yoctokit}"
checkout_cmd=(env "YOCTOKIT_DEV=$dev_mode" "KAS_BUILD_DIR=$build_dir"
    "KAS_REPO_REF_DIR=$cache_root/git-mirrors" "KAS_IMAGE_VERSION=$KAS_IMAGE_VERSION"
    "$kas_cmd")
[[ "$runner" == "container" ]] && checkout_cmd+=(--runtime-args "-e YOCTOKIT_DEV=${dev_mode}")
checkout_cmd+=(checkout "$kas_file")

if [[ $dry_run -eq 1 ]]; then
    pin_files=()
    IFS=: read -r -a parts <<<"$kas_file"
    for f in "${parts[@]}"; do
        [[ -f "$f" ]] || die "kas config $f not found"
        pin_files+=("$f")
        for ext in .lock.yml .lock.yaml .lock.json; do
            [[ -f "${f%.*}$ext" ]] && pin_files+=("${f%.*}$ext")
        done
    done
    pin="$(read_pin "${pin_files[@]}")"
    if [[ -f "$helper" ]]; then
        head="$(git -C sources/yoctokit rev-parse HEAD)"
        if [[ "$head" != "$pin" ]]; then
            printf 'build.sh: pin mismatch: sources/yoctokit is at %s, pinned commit is %s\n' "$head" "$pin"
            printf 'build.sh: would run: %s\n' "${checkout_cmd[*]}"
        fi
        exec "$helper" "${args[@]}"
    fi
    printf 'build.sh: sources/yoctokit missing; pinned commit is %s\n' "$pin"
    printf 'build.sh: would run: %s\n' "${checkout_cmd[*]}"
    printf 'build.sh: would run: %s %s\n' "$helper" "${args[*]}"
    exit 0
fi

mkdir -p "${cache_root}/git-mirrors"
"${checkout_cmd[@]}"
exec "$helper" "${args[@]}"
