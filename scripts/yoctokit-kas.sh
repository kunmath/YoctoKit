#!/usr/bin/env bash
# Thin wrapper around kas / kas-container with YoctoKit cache, dev-mode and
# local YoctoKit checkout handling.
set -euo pipefail

KAS_IMAGE_VERSION_PIN="5.5"

usage() {
    cat <<'EOF'
Usage: yoctokit-kas.sh [--dev] [--native|--container] [--build-dir DIR]
                       [--runtime-args ARGS] [--kvm] [--dry-run]
                       <build|checkout|shell|dump|clean> [kas-file] [-- extra-args...]

Environment:
  YOCTOKIT_RUNNER     container | native (default: auto-detect)
  YOCTOKIT_DEV        1 enables dev mode (same as --dev)
  YOCTOKIT_CACHE_DIR  shared cache root (default: ${XDG_CACHE_HOME:-~/.cache}/yoctokit)
  YOCTOKIT_DIR        local YoctoKit checkout to use instead of the pinned repo
  YOCTOKIT_CA_BUNDLE  optional CA bundle forwarded to kas
EOF
}

die() {
    printf 'yoctokit-kas: error: %s\n' "$*" >&2
    exit 1
}

warn() {
    printf 'yoctokit-kas: warning: %s\n' "$*" >&2
}

shell_quote() {
    local arg="$1"
    if [[ "$arg" =~ ^[A-Za-z0-9_./:=,@+%-]+$ ]]; then
        printf '%s' "$arg"
    else
        printf "'%s'" "${arg//\'/\'\\\'\'}"
    fi
}

dev_mode=0
if [[ "${YOCTOKIT_DEV:-0}" == "1" ]]; then
    dev_mode=1
fi
runner="${YOCTOKIT_RUNNER:-}"
build_dir=""
dry_run=0
use_kvm=0
runtime_args=()
subcmd=""
kas_file=""
extra_args=()

while [[ $# -gt 0 ]]; do
    case "$1" in
        --dev) dev_mode=1 ;;
        --native) runner="native" ;;
        --container) runner="container" ;;
        --build-dir)
            [[ $# -ge 2 ]] || die "--build-dir requires an argument"
            build_dir="$2"
            shift
            ;;
        --runtime-args)
            [[ $# -ge 2 ]] || die "--runtime-args requires an argument"
            runtime_args+=("$2")
            shift
            ;;
        --kvm) use_kvm=1 ;;
        --dry-run) dry_run=1 ;;
        -h|--help) usage; exit 0 ;;
        --)
            shift
            extra_args=("$@")
            break
            ;;
        -*)
            usage >&2
            die "unknown option: $1"
            ;;
        *)
            if [[ -z "$subcmd" ]]; then
                subcmd="$1"
            elif [[ -z "$kas_file" ]]; then
                kas_file="$1"
            else
                usage >&2
                die "unexpected argument: $1"
            fi
            ;;
    esac
    shift
done

case "$subcmd" in
    build|checkout|shell|dump|clean) ;;
    "")
        usage >&2
        die "missing subcommand"
        ;;
    *)
        usage >&2
        die "unsupported subcommand: ${subcmd} (supported: build, checkout, shell, dump, clean)"
        ;;
esac

if [[ -z "$kas_file" ]]; then
    [[ -f kas/product.yml ]] || die "no kas file given and kas/product.yml not found in ${PWD}"
    kas_file="kas/product.yml"
fi

if [[ -z "$runner" ]]; then
    if command -v kas-container >/dev/null 2>&1 &&
        { command -v docker >/dev/null 2>&1 || command -v podman >/dev/null 2>&1; }; then
        runner="container"
    elif command -v kas >/dev/null 2>&1; then
        runner="native"
    else
        die "neither kas-container (with docker/podman) nor kas is installed"
    fi
fi
case "$runner" in
    container|native) ;;
    *) die "invalid YOCTOKIT_RUNNER: ${runner} (expected container or native)" ;;
esac

if [[ -z "$build_dir" ]]; then
    if [[ "$dev_mode" -eq 1 ]]; then
        build_dir="${PWD}/build-dev"
    else
        build_dir="${PWD}/build"
    fi
fi

cache_root="${YOCTOKIT_CACHE_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/yoctokit}"

export YOCTOKIT_DEV="$dev_mode"
export KAS_BUILD_DIR="$build_dir"
export DL_DIR="${cache_root}/downloads"
export SSTATE_DIR="${cache_root}/sstate-cache"
export BB_HASHSERVE_DB_DIR="${cache_root}/hashserv"
export KAS_REPO_REF_DIR="${cache_root}/git-mirrors"

env_names=(YOCTOKIT_DEV KAS_BUILD_DIR DL_DIR SSTATE_DIR BB_HASHSERVE_DB_DIR KAS_REPO_REF_DIR)

if [[ "$runner" == "container" ]]; then
    export KAS_IMAGE_VERSION="$KAS_IMAGE_VERSION_PIN"
    env_names+=(KAS_IMAGE_VERSION)
    # kas-container does not forward arbitrary host variables.
    runtime_args+=("-e YOCTOKIT_DEV=${dev_mode}")
fi

if git rev-parse --show-toplevel >/dev/null 2>&1; then
    repo_root="$(git rev-parse --show-toplevel)"
else
    repo_root="$PWD"
fi

if [[ "$runner" == "container" && -f "${repo_root}/.git" ]]; then
    gitdir_line="$(sed -n 's/^gitdir:[[:space:]]*//p' "${repo_root}/.git" | head -n 1)"
    if [[ -n "$gitdir_line" && "$gitdir_line" != /* ]]; then
        die "${repo_root} is a git worktree with a relative gitdir (${gitdir_line}); this cannot be resolved inside the container. Use --native or a regular clone."
    fi
    warn "${repo_root} is a git worktree; its gitdir (${gitdir_line}) may not be visible inside the container"
fi

require_mountable_path() {
    local what="$1" path="$2"
    if [[ "$path" =~ [[:space:]:] ]]; then
        die "${what} (${path}) contains whitespace or ':'; kas-container --runtime-args and the container runtime's -v option cannot pass such bind-mount paths safely. Use a path without whitespace or ':', or --native."
    fi
}

if [[ -n "${YOCTOKIT_CA_BUNDLE:-}" ]]; then
    [[ -f "$YOCTOKIT_CA_BUNDLE" ]] || die "YOCTOKIT_CA_BUNDLE does not exist: ${YOCTOKIT_CA_BUNDLE}"
    ca_bundle="$(cd "$(dirname "$YOCTOKIT_CA_BUNDLE")" && pwd)/$(basename "$YOCTOKIT_CA_BUNDLE")"
    if [[ "$runner" == "container" ]]; then
        require_mountable_path "YOCTOKIT_CA_BUNDLE" "$ca_bundle"
        ca_in="/etc/ssl/certs/yoctokit-ca-bundle.pem"
        runtime_args+=("-v ${ca_bundle}:${ca_in}:ro -e SSL_CERT_FILE=${ca_in} -e GIT_SSL_CAINFO=${ca_in} -e REQUESTS_CA_BUNDLE=${ca_in} -e CURL_CA_BUNDLE=${ca_in}")
    else
        export SSL_CERT_FILE="$ca_bundle" GIT_SSL_CAINFO="$ca_bundle" REQUESTS_CA_BUNDLE="$ca_bundle" CURL_CA_BUNDLE="$ca_bundle"
    fi
fi

kas_config="$kas_file"

if [[ -n "${YOCTOKIT_DIR:-}" ]]; then
    if [[ "${CI:-}" == "true" || "${CI:-}" == "1" ]]; then
        die "YOCTOKIT_DIR must not be used in CI (CI=${CI}); CI builds must use the pinned YoctoKit revision"
    fi
    [[ -d "$YOCTOKIT_DIR" ]] || die "YOCTOKIT_DIR is not a directory: ${YOCTOKIT_DIR}"
    yoctokit_dir="$(cd "$YOCTOKIT_DIR" && pwd)"

    if [[ "$runner" == "container" ]]; then
        if [[ -f "${yoctokit_dir}/.git" ]]; then
            die "YOCTOKIT_DIR (${yoctokit_dir}) is a git worktree; worktree mounts are unsupported in container mode because its gitdir lives outside the mounted directory. Use a regular clone or --native."
        fi
        require_mountable_path "YOCTOKIT_DIR" "$yoctokit_dir"
        yk_path="/yoctokit"
        runtime_args+=("-v ${yoctokit_dir}:/yoctokit:ro")
    else
        yk_path="$yoctokit_dir"
    fi

    overlay_dir="${repo_root}/.yoctokit"

    # Checks every reachable config (inputs, includes, lock siblings) for a
    # yoctokit url override, then writes the overlay as properly escaped YAML.
    python3 - "$repo_root" "$yoctokit_dir" "$yk_path" "$overlay_dir" "$kas_file" <<'PY' ||
import os
import subprocess
import sys
import yaml

repo_root, yoctokit_dir, yk_path, overlay_dir, chain = sys.argv[1:6]
visited = set()
bad = []


repo_dirs = {}
deferred = []


def lock_sibling(path):
    stem, ext = os.path.splitext(path)
    if ext in (".yml", ".yaml", ".json") and not stem.endswith(".lock"):
        lock = stem + ".lock" + ext
        if os.path.isfile(lock):
            return lock
    return None


def resolve(name, base_root, including_dir):
    if os.path.isabs(name):
        return name
    for root in (base_root, including_dir):
        candidate = os.path.join(root, name)
        if os.path.isfile(candidate):
            return candidate
    return os.path.join(base_root, name)


def register_repos(repos):
    for rid, spec in repos.items():
        if rid in repo_dirs:
            continue
        spec = spec if isinstance(spec, dict) else {}
        if rid == "yoctokit":
            repo_dirs[rid] = yoctokit_dir
        elif spec.get("path"):
            repo_dirs[rid] = os.path.join(repo_root, spec["path"])
        elif not spec.get("url"):
            repo_dirs[rid] = repo_root
        elif os.path.isdir(os.path.join(repo_root, "sources", rid)):
            repo_dirs[rid] = os.path.join(repo_root, "sources", rid)


def inspect(path, base_root):
    real = os.path.realpath(path)
    if real in visited:
        return
    visited.add(real)
    try:
        with open(real, encoding="utf-8") as fh:
            data = yaml.safe_load(fh) or {}
    except OSError as exc:
        print(f"yoctokit-kas: error: cannot read {path}: {exc}", file=sys.stderr)
        sys.exit(1)
    if not isinstance(data, dict):
        return
    repo = ((data.get("overrides") or {}).get("repos") or {}).get("yoctokit") or {}
    if isinstance(repo, dict) and repo.get("url") is not None:
        bad.append(path)
    register_repos(data.get("repos") or {})
    lock = lock_sibling(real)
    if lock:
        inspect(lock, base_root)
    for inc in (data.get("header") or {}).get("includes") or []:
        if isinstance(inc, str):
            inspect(resolve(inc, base_root, os.path.dirname(real)), base_root)
        elif isinstance(inc, dict) and inc.get("file"):
            rname = inc.get("repo")
            if rname is None:
                inspect(resolve(inc["file"], base_root, os.path.dirname(real)), base_root)
            else:
                deferred.append((rname, inc["file"]))


for cfg in chain.split(":"):
    if cfg:
        inspect(os.path.abspath(cfg), repo_root)

progress = True
while progress:
    progress = False
    for item in list(deferred):
        rname, fname = item
        root = repo_dirs.get(rname)
        if root is None:
            continue
        deferred.remove(item)
        target = os.path.join(root, fname)
        if os.path.isfile(target):
            inspect(target, root)
            progress = True

if bad:
    print("yoctokit-kas: error: overrides.repos.yoctokit.url is set in "
          + ", ".join(bad)
          + "; this conflicts with YOCTOKIT_DIR. Remove the url override.",
          file=sys.stderr)
    sys.exit(1)

os.makedirs(overlay_dir, exist_ok=True)
ignore_file = os.path.join(overlay_dir, ".gitignore")
if not os.path.exists(ignore_file):
    with open(ignore_file, "w", encoding="utf-8") as fh:
        fh.write("*\n")
else:
    with open(ignore_file, encoding="utf-8") as fh:
        existing = fh.read()
    probe = subprocess.run(
        ["git", "-C", repo_root, "check-ignore", "-q", "--no-index", ".yoctokit/local.yml"],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=False)
    if probe.returncode in (0, 1):
        ignored = probe.returncode == 0
    else:
        ignored = False
        for line in existing.splitlines():
            rule = line.strip()
            if rule in ("*", "local.yml", "/local.yml"):
                ignored = True
            elif rule in ("!*", "!local.yml", "!/local.yml"):
                ignored = False
    if not ignored:
        with open(ignore_file, "a", encoding="utf-8") as fh:
            if existing and not existing.endswith("\n"):
                fh.write("\n")
            fh.write("local.yml\n")
overlay = {
    "header": {"version": 23},
    "repos": {"yoctokit": {"url": None, "branch": None, "path": yk_path}},
    "overrides": {"repos": {"yoctokit": {"branch": None, "commit": None}}},
}
with open(os.path.join(overlay_dir, "local.yml"), "w", encoding="utf-8") as fh:
    yaml.safe_dump(overlay, fh, default_flow_style=False, sort_keys=False)
PY
        die "cannot use YOCTOKIT_DIR with the given kas configuration (see above)"

    if [[ "$(cd "$PWD" && pwd -P)" == "$(cd "$repo_root" && pwd -P)" ]]; then
        kas_config="${kas_config}:.yoctokit/local.yml"
    else
        [[ "$overlay_dir" != *:* ]] || die "repository path ${repo_root} contains ':'; run from the repository root instead"
        kas_config="${kas_config}:${overlay_dir}/local.yml"
    fi
fi

cmd=()
if [[ "$runner" == "container" ]]; then
    cmd+=(kas-container)
    if [[ "$use_kvm" -eq 1 ]]; then
        cmd+=(--kvm)
    fi
    if [[ ${#runtime_args[@]} -gt 0 ]]; then
        joined="${runtime_args[*]}"
        cmd+=(--runtime-args "$joined")
    fi
else
    cmd+=(kas)
    if [[ ${#runtime_args[@]} -gt 0 ]]; then
        warn "--runtime-args ignored in native mode"
    fi
fi
cmd+=("$subcmd" "$kas_config")
if [[ ${#extra_args[@]} -gt 0 ]]; then
    cmd+=("${extra_args[@]}")
fi

if [[ "$dry_run" -eq 1 ]]; then
    line=""
    for name in "${env_names[@]}"; do
        line+="${name}=$(shell_quote "${!name}") "
    done
    for arg in "${cmd[@]}"; do
        line+="$(shell_quote "$arg") "
    done
    printf '%s\n' "${line% }"
    exit 0
fi

# kas-container requires KAS_REPO_REF_DIR to exist on the host.
mkdir -p "$DL_DIR" "$SSTATE_DIR" "$BB_HASHSERVE_DB_DIR" "$KAS_REPO_REF_DIR"
exec "${cmd[@]}"
