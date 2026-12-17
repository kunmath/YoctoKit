#!/usr/bin/env bash
# Launch a YoctoKit image under runqemu inside the kas environment.
set -euo pipefail

usage() {
    cat <<'EOF'
Usage: run-qemu.sh [--machine qemuarm64|qemux86-64] [--dev] [--build-dir DIR]
                   [--image NAME] [--ovmf|--wic] [--snapshot] [--data-disk FILE]
                   [--ssh-port 2222] [--headless|--gui] [--native|--container]
                   [--kas-file FILE] [--dry-run]
EOF
}

die() {
    printf 'run-qemu: error: %s\n' "$*" >&2
    exit 1
}

script_dir="$(cd "$(dirname "$0")" && pwd)"
yoctokit_kas="${script_dir}/yoctokit-kas.sh"

machine="qemuarm64"
image="yoctokit-image-minimal"
ssh_port="2222"
headless=1
ovmf=0
wic=0
snapshot=0
data_disk=""
kas_file=""
runner="${YOCTOKIT_RUNNER:-}"
kas_opts=()

while [[ $# -gt 0 ]]; do
    case "$1" in
        --machine)
            [[ $# -ge 2 ]] || die "--machine requires an argument"
            machine="$2"; shift ;;
        --image)
            [[ $# -ge 2 ]] || die "--image requires an argument"
            image="$2"; shift ;;
        --build-dir)
            [[ $# -ge 2 ]] || die "--build-dir requires an argument"
            kas_opts+=(--build-dir "$2"); shift ;;
        --data-disk)
            [[ $# -ge 2 ]] || die "--data-disk requires an argument"
            data_disk="$2"; shift ;;
        --ssh-port)
            [[ $# -ge 2 ]] || die "--ssh-port requires an argument"
            ssh_port="$2"; shift ;;
        --kas-file)
            [[ $# -ge 2 ]] || die "--kas-file requires an argument"
            kas_file="$2"; shift ;;
        --dev) kas_opts+=(--dev) ;;
        --ovmf) ovmf=1 ;;
        --wic) wic=1 ;;
        --snapshot) snapshot=1 ;;
        --headless) headless=1 ;;
        --gui) headless=0 ;;
        --native) runner="native" ;;
        --container) runner="container" ;;
        --dry-run) kas_opts+=(--dry-run) ;;
        -h|--help) usage; exit 0 ;;
        *) usage >&2; die "unknown argument: $1" ;;
    esac
    shift
done

case "$machine" in
    qemuarm64) guest_arch="aarch64" ;;
    qemux86-64) guest_arch="x86_64" ;;
    *) die "unsupported machine: ${machine} (expected qemuarm64 or qemux86-64)" ;;
esac
if [[ "$wic" -eq 1 && "$ovmf" -eq 1 ]]; then
    die "--wic and --ovmf are mutually exclusive (--ovmf already boots the wic image with UEFI firmware)"
fi
if ! [[ "$ssh_port" =~ ^[0-9]+$ ]] || (( ssh_port <= 0 || ssh_port >= 65536 )); then
    die "invalid --ssh-port: ${ssh_port}"
fi

if [[ -z "$runner" ]]; then
    if command -v kas-container >/dev/null 2>&1 &&
        { command -v docker >/dev/null 2>&1 || command -v podman >/dev/null 2>&1; }; then
        runner="container"
    else
        runner="native"
    fi
fi
kas_opts+=("--${runner}")

runqemu_args=("$machine" "$image")
if [[ "$ovmf" -eq 1 ]]; then
    runqemu_args+=(wic ovmf)
elif [[ "$wic" -eq 1 ]]; then
    runqemu_args+=(wic)
else
    runqemu_args+=(ext4)
fi
runqemu_args+=(slirp)
if [[ "$headless" -eq 1 ]]; then
    runqemu_args+=(nographic)
fi
if [[ "$snapshot" -eq 1 ]]; then
    runqemu_args+=(snapshot)
fi

if [[ -r /dev/kvm && -w /dev/kvm && "$(uname -m)" == "$guest_arch" ]]; then
    runqemu_args+=(kvm)
    if [[ "$runner" == "container" ]]; then
        kas_opts+=(--kvm)
    fi
fi

if [[ "$runner" == "container" ]]; then
    if ! python3 - "$ssh_port" <<'PY'
import socket, sys
s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
try:
    s.bind(("127.0.0.1", int(sys.argv[1])))
except OSError:
    sys.exit(1)
finally:
    s.close()
PY
    then
        die "host port 127.0.0.1:${ssh_port} is already in use; choose another with --ssh-port"
    fi
    slirp_opt="-netdev user,id=net0,hostfwd=tcp::${ssh_port}-:22"
    kas_opts+=(--runtime-args "-p 127.0.0.1:${ssh_port}:${ssh_port}")
else
    slirp_opt="-netdev user,id=net0,hostfwd=tcp:127.0.0.1:${ssh_port}-:22"
fi

if [[ -n "$data_disk" ]]; then
    [[ -f "$data_disk" ]] || die "data disk not found: ${data_disk}"
    data_disk="$(cd "$(dirname "$data_disk")" && pwd)/$(basename "$data_disk")"
    if [[ "$data_disk" =~ [[:space:],\'\"\\] ]]; then
        die "data disk path (${data_disk}) contains whitespace, ',', quotes or '\\'; runqemu shlex-splits qemuparams and QEMU -drive uses ',' as a delimiter"
    fi
    if [[ "$runner" == "container" && "$data_disk" == *:* ]]; then
        die "data disk path (${data_disk}) contains ':'; it cannot be bind-mounted via kas-container --runtime-args"
    fi
    runqemu_args+=("qemuparams=-drive file=${data_disk},if=virtio,format=raw")
    if [[ "$runner" == "container" ]]; then
        kas_opts+=(--runtime-args "-v ${data_disk}:${data_disk}")
    fi
fi

inner="QB_SLIRP_OPT=$(printf '%q' "$slirp_opt") runqemu"
for arg in "${runqemu_args[@]}"; do
    inner+=" $(printf '%q' "$arg")"
done

kas_args=("${kas_opts[@]}" shell)
if [[ -n "$kas_file" ]]; then
    kas_args+=("$kas_file")
fi
kas_args+=(-- -c "$inner")

exec "$yoctokit_kas" "${kas_args[@]}"
