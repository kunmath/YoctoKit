#!/usr/bin/env bash
# YoctoKit validation driver.
#   --ci     Tier 0: unit tests, script tests and shellcheck (default, CI)
#   --parse  Tier 1: BitBake parse/env checks, yocto-check-layer, negative sanity (CI & local)
#   --full   Tier 2: local builds, QEMU/RAUC qualification and starter verification
# Remote snippets are single-quoted on purpose: they expand inside kas shell.
# shellcheck disable=SC2016
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# Overridable only so unit tests can substitute stubs; --container and the
# pinned kas image version are always passed.
KAS_BIN="${YOCTOKIT_KAS_BIN:-${REPO_ROOT}/scripts/yoctokit-kas.sh}"
RUN_QEMU_BIN="${YOCTOKIT_RUN_QEMU_BIN:-${REPO_ROOT}/scripts/run-qemu.sh}"
STARTER_VERIFY="${YOCTOKIT_STARTER_VERIFY_BIN:-${REPO_ROOT}/tests/verify_starter_local.sh}"
KAS_IMAGE_VERSION_PIN="5.5"
MACHINES=(qemuarm64 qemux86-64 genericx86-64 raspberrypi4-64 raspberrypi5)
IMAGE="yoctokit-image-minimal"
BUNDLE="yoctokit-update-bundle"
# runqemu only accepts image paths containing "-image-" or ".rootfs.".
SCRATCH_WIC="yoctokit-image-minimal-qemux86-64.rootfs-dev-scratch.wic"
SCRATCH_WIC_ARM64="yoctokit-image-minimal-qemuarm64.rootfs-dev-scratch.wic"
# Authentic RAUC/OpenSSL CMS signature or certificate verification failures.
SIG_REJECT_RE='((signature|certificate|cms|signer)[[:space:]_-]+.*(verif|fail|error|untrust|invalid|mismatch|unknown|reject)|verif(y|ying|ication)[[:space:]]+.*(signature|certificate|cms|signer)|self-signed certificate|unable to get local issuer certificate)'
GRUB_CFG="${REPO_ROOT}/meta-yoctokit/files/wic/yoctokit-rauc-grub.cfg"

WORK_DIR=""
WORK_REL=""
GRUB_CFG_BACKUP=""
QEMU_PIDS=()
QEMU_CIDFILES=()

usage() {
    cat <<'EOF'
Usage: validate.sh [--ci|--parse|--full] [-h|--help]

  --ci     Tier 0 (default): Python unit tests, tests/test_scripts.sh, shellcheck.
           shellcheck is mandatory when CI=true; skipped with a warning locally.
  --parse  Tier 1 (CI & local): Tier 0, then BitBake parse/graph across machines
           and features, bitbake -e assertions, rauc-conf unpack check,
           yocto-check-layer and parse-time negative sanity checks.
           Optional: --phase <all|parse-matrix|env-negative|check-layer-core|check-layer-dynamic>
  --full   Tier 2 (local): Tier 1, then image builds, QEMU and RAUC A/B
           qualification, checksum regressions, production negative QA and
           tests/verify_starter_local.sh.

Tier 1 and Tier 2 always run kas-container (--container, KAS_IMAGE_VERSION=5.5).
EOF
}

log() {
    printf '==> %s\n' "$*"
}

warn() {
    printf 'validate: warning: %s\n' "$*" >&2
}

die() {
    printf 'validate: error: %s\n' "$*" >&2
    exit 1
}

container_engine() {
    local engine="${KAS_CONTAINER_ENGINE:-${KAS_DOCKER_ENGINE:-}}"
    if [[ -z "$engine" ]]; then
        if command -v docker >/dev/null 2>&1; then
            engine=docker
        elif command -v podman >/dev/null 2>&1; then
            engine=podman
        fi
    fi
    printf '%s' "$engine"
}

stop_tracked_containers() {
    local engine cidfile cid
    engine="$(container_engine)"
    for cidfile in "${QEMU_CIDFILES[@]:-}"; do
        [[ -n "$cidfile" && -f "$cidfile" ]] || continue
        cid="$(tr -d '[:space:]' <"$cidfile" 2>/dev/null || true)"
        [[ -n "$cid" && -n "$engine" ]] || continue
        if command -v "$engine" >/dev/null 2>&1; then
            "$engine" rm -f "$cid" >/dev/null 2>&1 || true
        fi
    done
    QEMU_CIDFILES=()
}

# terminate_qemu_procs GRACE_SECONDS: wait for a graceful exit, then kill each
# tracked process group and its container.
terminate_qemu_procs() {
    local grace="$1" pid i
    for pid in "${QEMU_PIDS[@]:-}"; do
        [[ -n "$pid" ]] || continue
        for ((i = 0; i < grace; i++)); do
            kill -0 "$pid" 2>/dev/null || break
            sleep 1
        done
        if kill -0 "$pid" 2>/dev/null; then
            kill -TERM -- "-$pid" 2>/dev/null || true
            kill -TERM "$pid" 2>/dev/null || true
            stop_tracked_containers
            for ((i = 0; i < 10; i++)); do
                kill -0 "$pid" 2>/dev/null || break
                sleep 0.5
            done
        fi
        # Reap stragglers (grandchildren holding the group) even if the leader exited.
        kill -KILL -- "-$pid" 2>/dev/null || true
        kill -KILL "$pid" 2>/dev/null || true
        wait "$pid" 2>/dev/null || true
    done
    stop_tracked_containers
    QEMU_PIDS=()
    QEMU_CIDFILES=()
}

cleanup() {
    local grace=0
    if [[ ${#QEMU_PIDS[@]} -gt 0 && -n "$GUEST_PORT" && -n "$WORK_DIR" && -f "${WORK_DIR}/guest.py" ]]; then
        if guest run "systemctl poweroff" >/dev/null 2>&1; then
            grace=10
        fi
    fi
    terminate_qemu_procs "$grace"
    if [[ -n "$GRUB_CFG_BACKUP" && -f "$GRUB_CFG_BACKUP" ]]; then
        cp "$GRUB_CFG_BACKUP" "$GRUB_CFG"
    fi
    if [[ -n "$WORK_DIR" && -d "$WORK_DIR" ]]; then
        rm -rf "$WORK_DIR"
    fi
}
trap cleanup EXIT

is_ci() {
    [[ "${CI:-}" == "true" || "${CI:-}" == "1" ]]
}

# ---------------------------------------------------------------- Tier 0 ---

run_ci() {
    cd "$REPO_ROOT"
    log "Tier 0: Python unit tests"
    python3 -m unittest discover -s tests -p "test_*.py" -v

    log "Tier 0: tests/test_scripts.sh"
    bash tests/test_scripts.sh

    log "Tier 0: shellcheck scripts/*.sh"
    if command -v shellcheck >/dev/null 2>&1; then
        shellcheck scripts/*.sh
    elif is_ci; then
        die "shellcheck is required when CI=true but is not installed"
    else
        warn "shellcheck not installed; skipping (install it to match CI)"
    fi
    log "Tier 0 passed"
}

# -------------------------------------------------------------- helpers ---

setup_work_dir() {
    if [[ -n "$WORK_DIR" ]]; then
        return
    fi
    mkdir -p "${REPO_ROOT}/.yoctokit"
    WORK_DIR="$(mktemp -d "${REPO_ROOT}/.yoctokit/validate.XXXXXX")"
    WORK_REL="${WORK_DIR#"${REPO_ROOT}/"}"
}

# BitBake-side path of a work file; valid both natively and in kas-container.
bb_path() {
    printf '${YOCTOKIT_REPO_ROOT}/%s/%s' "$WORK_REL" "$1"
}

generate_fixtures() {
    if [[ -n "${FIXTURES_READY:-}" ]]; then
        return
    fi
    command -v openssl >/dev/null 2>&1 || die "openssl is required for Tier 1/2"
    log "Generating temporary test CA (CN=YoctoKit-Tier1-Test-CA) and dev keys"
    mkdir -p "${WORK_DIR}/test-ca"
    openssl req -x509 -newkey rsa:4096 -nodes -days 30 \
        -subj "/CN=YoctoKit-Tier1-Test-CA" \
        -keyout "${WORK_DIR}/test-ca/test-key.pem" \
        -out "${WORK_DIR}/test-ca/test-cert.pem" >/dev/null 2>&1
    cp "${WORK_DIR}/test-ca/test-cert.pem" "${WORK_DIR}/test-ca/tier1-test-ca.pem"
    "${REPO_ROOT}/scripts/gen-dev-keys.sh" --out-dir "${WORK_DIR}/dev-keys" >/dev/null
    ssh-keygen -q -t ed25519 -N "" -C yoctokit-validate -f "${WORK_DIR}/guest_id" >/dev/null
    cp "${WORK_DIR}/guest_id.pub" "${WORK_DIR}/authorized_keys"
    write_guest_helper
    FIXTURES_READY=1
}

# write_overlay NAME CONTENT -> prints the repo-relative overlay path
write_overlay() {
    local name="$1" content="$2"
    local path="${WORK_DIR}/${name}.yml"
    {
        printf 'header:\n  version: 23\n\nlocal_conf_header:\n  90-validate-%s: |\n' "$name"
        printf '%s\n' "$content" | sed 's/^/    /'
    } >"$path"
    printf '%s' "${WORK_REL}/${name}.yml"
}

prod_keys_overlay() {
    write_overlay prod-keys "$(printf 'YOCTOKIT_RAUC_KEYRING = "%s"\nRAUC_KEY_FILE = "%s"\nRAUC_CERT_FILE = "%s"' \
        "$(bb_path test-ca/tier1-test-ca.pem)" "$(bb_path test-ca/test-key.pem)" "$(bb_path test-ca/test-cert.pem)")"
}

dev_keys_overlay() {
    write_overlay dev-keys "$(printf 'YOCTOKIT_KEYS_DIR = "%s"' "$(bb_path dev-keys)")"
}

guest_access_overlay() {
    write_overlay guest-access "$(printf 'YOCTOKIT_SSH_AUTHORIZED_KEYS = "%s"' "$(bb_path authorized_keys)")"
}

kas() {
    KAS_IMAGE_VERSION="$KAS_IMAGE_VERSION_PIN" "$KAS_BIN" --container "$@"
}

# kas_root_expr: shell snippet setting R to the repo root as seen inside kas.
# kas-container does not export KAS_WORK_DIR into the shell, but
# oe-init-build-env always exports BUILDDIR (e.g. /work/build).
kas_root_expr() {
    printf 'R=%q; if [ -n "${BUILDDIR:-}" ] && [ -f "${BUILDDIR}/../kas/base.yml" ]; then R="$(cd "${BUILDDIR}/.." && pwd)"; elif [ -n "${KAS_WORK_DIR:-}" ]; then R="${KAS_WORK_DIR}"; fi;' "$REPO_ROOT"
}

# kas_shell [--dev] CONFIG COMMAND; the command sees WREL (work dir relative
# to the repo root) and W (work dir as seen inside kas).
kas_shell() {
    local mode=()
    if [[ "$1" == "--dev" ]]; then
        mode=(--dev)
        shift
    fi
    local config="$1" cmd="$2" prefix
    printf -v prefix 'WREL=%q; %s W="${R}/${WREL}"; ' "$WORK_REL" "$(kas_root_expr)"
    (cd "$REPO_ROOT" && kas "${mode[@]}" shell "$config" -- -c "${prefix}${cmd}")
}

compose() {
    local parts=("kas/base.yml" "kas/machines/$1.yml")
    shift
    local f
    for f in "$@"; do
        case "$f" in
            *.yml) parts+=("$f") ;;
            *) parts+=("kas/features/${f}.yml") ;;
        esac
    done
    local IFS=:
    printf '%s' "${parts[*]}"
}

# ---------------------------------------------------------------- Tier 1 ---

parse_matrix() {
    local m prod_keys dev_keys
    prod_keys="$(prod_keys_overlay)"
    dev_keys="$(dev_keys_overlay)"

    local rpi_license
    rpi_license="$(write_overlay rpi-license 'LICENSE_FLAGS_ACCEPTED += "synaptics-killswitch"')"

    for m in "${MACHINES[@]}"; do
        log "Tier 1: parse ${m} (base)"
        case "$m" in
            raspberrypi*) kas_shell "$(compose "$m" "$rpi_license")" "bitbake -g ${IMAGE}" ;;
            *) kas_shell "$(compose "$m")" "bitbake -g ${IMAGE}" ;;
        esac
    done

    log "Tier 1: parse qemux86-64 with ssh networking weston containers cve"
    kas_shell "$(compose qemux86-64 ssh networking weston containers cve)" \
        "bitbake -g ${IMAGE}"

    log "Tier 1: parse qemuarm64 with ssh ro-rootfs containers"
    kas_shell "$(compose qemuarm64 ssh ro-rootfs containers)" \
        "bitbake -g ${IMAGE}"

    log "Tier 1: parse qemux86-64 + rauc-qemux86-64 (prod, test CA)"
    kas_shell "$(compose qemux86-64 rauc-qemux86-64 "$prod_keys")" \
        "bitbake -g ${IMAGE} ${BUNDLE}"

    log "Tier 1: parse qemux86-64 + rauc-qemux86-64 + ro-rootfs (--dev)"
    kas_shell --dev "$(compose qemux86-64 rauc-qemux86-64 ro-rootfs "$dev_keys")" \
        "bitbake -g ${IMAGE} ${BUNDLE}"

    log "Tier 1: parse qemuarm64 + rauc-qemuarm64 (prod, test CA)"
    kas_shell "$(compose qemuarm64 rauc-qemuarm64 "$prod_keys")" \
        "bitbake -g ${IMAGE} ${BUNDLE}"

    log "Tier 1: parse qemuarm64 + rauc-qemuarm64 + ro-rootfs (--dev)"
    kas_shell --dev "$(compose qemuarm64 rauc-qemuarm64 ro-rootfs "$dev_keys")" \
        "bitbake -g ${IMAGE} ${BUNDLE}"
}

env_assertions() {
    local prod_keys
    prod_keys="$(prod_keys_overlay)"

    log "Tier 1: bitbake -e assertions"
    kas_shell "$(compose qemux86-64 ssh containers)" '
        set -e
        env_out=$(bitbake -e yoctokit-image-minimal)
        printf "%s\n" "$env_out" | grep -E "^IMAGE_INSTALL=\".*packagegroup-yoctokit-ssh" >/dev/null
        printf "%s\n" "$env_out" | grep -Fx "IMAGE_LINK_NAME=\"yoctokit-image-minimal-qemux86-64.rootfs\"" >/dev/null
        printf "%s\n" "$env_out" | grep -Fx "CONTAINER_PROFILE=\"podman\"" >/dev/null
        install=$(printf "%s\n" "$env_out" | sed -n "s/^IMAGE_INSTALL=\"\(.*\)\"$/ \1 /p")
        case "$install" in *" packagegroup-core-boot "*) ;; *) echo "IMAGE_INSTALL lacks packagegroup-core-boot" >&2; exit 1 ;; esac
        case "$install" in *" packagegroup-yoctokit-base "*) ;; *) echo "IMAGE_INSTALL lacks packagegroup-yoctokit-base" >&2; exit 1 ;; esac
        case "$install" in *" packagegroup-base-extended "*) echo "IMAGE_INSTALL has packagegroup-base-extended" >&2; exit 1 ;; esac
        pg_out=$(bitbake -e packagegroup-yoctokit-base)
        for v in MACHINE_EXTRA_RDEPENDS DISTRO_EXTRA_RDEPENDS MACHINE_EXTRA_RRECOMMENDS DISTRO_EXTRA_RRECOMMENDS; do
            printf "%s\n" "$pg_out" | grep -F "\${$v}" >/dev/null
        done
        ctr_out=$(bitbake -e packagegroup-yoctokit-containers)
        printf "%s\n" "$ctr_out" | grep -E "^RDEPENDS:packagegroup-yoctokit-containers=\".*\bpodman\b" >/dev/null'

    log "Tier 1: CONTAINER_PROFILE precedence"
    kas_shell "$(compose qemux86-64 containers "$(write_overlay ctr-early 'CONTAINER_PROFILE = "docker"')")" '
        set -e
        test "$(bitbake-getvar --value CONTAINER_PROFILE)" = "docker"'
    kas_shell "$(compose qemux86-64 containers "$(write_overlay ctr-explicit 'YOCTOKIT_CONTAINER_PROFILE = "docker"')")" '
        set -e
        test "$(bitbake-getvar --value CONTAINER_PROFILE)" = "docker"'

    kas_shell --dev "$(compose qemux86-64)" '
        set -e
        env_out=$(bitbake -e yoctokit-image-minimal)
        printf "%s\n" "$env_out" | grep -Fx "IMAGE_LINK_NAME=\"yoctokit-image-minimal-qemux86-64.rootfs-dev\"" >/dev/null'

    log "Tier 1: rauc-qemux86-64 env and rauc-conf unpack"
    kas_shell "$(compose qemux86-64 rauc-qemux86-64 "$prod_keys")" '
        set -e
        test "$(bitbake-getvar --value QB_DRIVE_TYPE)" = "/dev/vd"
        test "$(bitbake-getvar --value EFI_PROVIDER)" = "grub-efi"
        deps=" $(bitbake-getvar -r yoctokit-image-minimal --value EXTRA_IMAGEDEPENDS) "
        case "$deps" in *" ovmf "*) ;; *) echo "EXTRA_IMAGEDEPENDS lacks ovmf: $deps" >&2; exit 1 ;; esac
        # Use do_unpack (zero native builds) rather than do_install (fakeroot/pseudo-native).
        bitbake -c unpack -f rauc-conf
        test "$(bitbake-getvar -r rauc-conf --value RAUC_KEYRING_FILE)" = "tier1-test-ca.pem"
        prefuncs=" $(bitbake-getvar -r rauc-conf --flag prefuncs --value do_install) "
        case "$prefuncs" in *" yoctokit_render_rauc_system_conf "*) ;; *) echo "do_install[prefuncs] lacks yoctokit_render_rauc_system_conf: $prefuncs" >&2; exit 1 ;; esac
        unpackdir=$(bitbake-getvar -r rauc-conf --value UNPACKDIR)
        test -f "$unpackdir/tier1-test-ca.pem"
        test -f "$unpackdir/system.conf.in"
        grep -Fq "@RAUC_KEYRING_FILE@" "$unpackdir/system.conf.in"'

    log "Tier 1: rauc-qemuarm64 env and rauc-conf unpack"
    kas_shell "$(compose qemuarm64 rauc-qemuarm64 "$prod_keys")" '
        set -e
        test "$(bitbake-getvar -r yoctokit-image-minimal --value QB_DEFAULT_BIOS)" = "u-boot.bin"
        test "$(bitbake-getvar -r yoctokit-image-minimal --value QB_DRIVE_TYPE)" = "/dev/vd"
        test "$(bitbake-getvar -r yoctokit-image-minimal --value WKS_FILE)" = "yoctokit-rauc-qemuarm64.wks.in"
        boot_files=" $(bitbake-getvar -r yoctokit-image-minimal --value IMAGE_BOOT_FILES) "
        for f in boot.scr uboot.env; do
            case "$boot_files" in *" $f "*) ;; *) echo "IMAGE_BOOT_FILES lacks $f: $boot_files" >&2; exit 1 ;; esac
        done
        deps=" $(bitbake-getvar -r yoctokit-image-minimal --value EXTRA_IMAGEDEPENDS) "
        case "$deps" in *" u-boot "*) ;; *) echo "EXTRA_IMAGEDEPENDS lacks u-boot: $deps" >&2; exit 1 ;; esac
        bitbake -c unpack -f rauc-conf
        test "$(bitbake-getvar -r rauc-conf --value RAUC_KEYRING_FILE)" = "tier1-test-ca.pem"
        unpackdir=$(bitbake-getvar -r rauc-conf --value UNPACKDIR)
        test -f "$unpackdir/tier1-test-ca.pem"
        test -f "$unpackdir/system.conf.in"
        grep -Fxq "bootloader=uboot" "$unpackdir/system.conf.in"'
}

check_layer_core() {
    log "Tier 1: yocto-check-layer (clean OE-Core baseline)"
    kas_shell "$(compose qemux86-64)" '
        set -e
        top=$(cd "$(bitbake-getvar --value COREBASE)/../.." && pwd)
        src="$top/sources"
        clean=$(mktemp -d)
        trap "rm -rf \"$clean\"" EXIT
        cd "$clean"
        . "$src/openembedded-core/oe-init-build-env" build >/dev/null
        yocto-check-layer --no-auto-dependency "$top/meta-yoctokit"'
}

check_layer_dynamic() {
    log "Tier 1: yocto-check-layer (dynamic layers: meta-rauc + meta-virtualization)"
    local check_cmd='yocto-check-layer --no-auto --no-auto-dependency "$top/meta-yoctokit" --additional-layers "$src/meta-rauc"'
    if [[ "${YOCTOKIT_CHECK_LAYER_FULL:-0}" == "1" ]]; then
        check_cmd='yocto-check-layer --no-auto --no-auto-dependency "$top/meta-yoctokit" --additional-layers "$src/meta-rauc" "$src/meta-virtualization" --dependency "$oe/meta-oe" "$oe/meta-python" "$oe/meta-networking" "$oe/meta-filesystems"'
    fi
    kas_shell "$(compose qemux86-64 kas/layers/meta-rauc.yml kas/layers/meta-virtualization.yml)" '
        set -e
        top=$(cd "$(bitbake-getvar --value COREBASE)/../.." && pwd)
        src="$top/sources"
        oe="$src/meta-openembedded"
        clean=$(mktemp -d)
        trap "rm -rf \"$clean\"" EXIT
        cd "$clean"
        . "$src/openembedded-core/oe-init-build-env" build >/dev/null
        # Full signature-leakage check with meta-rauc (where rauc-conf.bbappend lives).
        '"${check_cmd}"'
        # Verify meta-virtualization dynamic-layer activation parses cleanly and
        # keeps YoctoKit recipes inert on clean nodistro without features enabled.
        for l in "$oe/meta-oe" "$oe/meta-python" "$oe/meta-networking" "$oe/meta-filesystems" \
                 "$src/meta-rauc" "$src/meta-virtualization" "$top/meta-yoctokit"; do
            bitbake-layers add-layer "$l" >/dev/null
        done
        collections=" $(bitbake-getvar --value BBFILE_COLLECTIONS) "
        for c in rauc virtualization-layer yoctokit; do
            case "$collections" in
                *" $c "*) ;;
                *) echo "BBFILE_COLLECTIONS lacks $c with dynamic layers active" >&2; exit 1 ;;
            esac
        done
        bitbake -p
        if bitbake -n packagegroup-yoctokit-containers >/dev/null 2>&1; then
            echo "packagegroup-yoctokit-containers was not skipped on clean nodistro" >&2
            exit 1
        fi'
}

# expect_failure DESCRIPTION CONFIG COMMAND EXPECTED... (all must appear)
expect_failure() {
    local desc="$1" config="$2" cmd="$3" out expected
    shift 3
    log "Negative: ${desc}"
    if out="$(kas_shell "$config" "$cmd" 2>&1)"; then
        die "negative check '${desc}' unexpectedly succeeded"
    fi
    for expected in "$@"; do
        if ! grep -Fq -- "$expected" <<<"$out"; then
            printf '%s\n' "$out" >&2
            die "negative check '${desc}' did not report: ${expected}"
        fi
    done
}

# expect_task_failure DESCRIPTION CONFIG COMMAND TASK_RE FORBIDDEN_TASK_RE DIAG_RE...
# BitBake must fail with the TASK_RE task failure line (and not FORBIDDEN_TASK_RE),
# and every DIAG_RE (case-insensitive ERE) must appear in the output.
expect_task_failure() {
    local desc="$1" config="$2" cmd="$3" task_re="$4" forbidden_re="$5" out pat
    shift 5
    log "Negative: ${desc}"
    if out="$(kas_shell "$config" "$cmd" 2>&1)"; then
        die "negative check '${desc}' unexpectedly succeeded"
    fi
    if ! grep -Eq -- "$task_re" <<<"$out"; then
        printf '%s\n' "$out" >&2
        die "negative check '${desc}' did not fail in the expected task: ${task_re}"
    fi
    if grep -Eq -- "$forbidden_re" <<<"$out"; then
        printf '%s\n' "$out" >&2
        die "negative check '${desc}' failed in the wrong task: ${forbidden_re}"
    fi
    for pat in "$@"; do
        if ! grep -Eiq -- "$pat" <<<"$out"; then
            printf '%s\n' "$out" >&2
            die "negative check '${desc}' did not report: ${pat}"
        fi
    done
}

negative_checks() {
    expect_failure "unknown feature token" \
        "$(compose qemux86-64 "$(write_overlay neg-unknown 'YOCTOKIT_FEATURES += "bogus"')")" \
        "bitbake -p" "Unknown YoctoKit feature 'bogus' in YOCTOKIT_FEATURES"

    expect_failure "invalid YOCTOKIT_DEV value" \
        "$(compose qemux86-64 "$(write_overlay neg-dev 'YOCTOKIT_DEV = "2"')")" \
        "bitbake -p" "YOCTOKIT_DEV must be '0' or '1', got '2'"

    expect_failure "rauc-qemux86-64 on a non-qemux86-64 machine" \
        "$(compose qemuarm64 rauc-qemux86-64 "$(prod_keys_overlay)")" \
        "bitbake -p" "MACHINE = \"qemux86-64\", got 'qemuarm64'."

    expect_failure "rauc-qemuarm64 on a non-qemuarm64 machine" \
        "$(compose qemux86-64 rauc-qemuarm64 "$(prod_keys_overlay)")" \
        "bitbake -p" "MACHINE = \"qemuarm64\", got 'qemux86-64'."

    expect_failure "both RAUC reference profiles enabled" \
        "$(compose qemux86-64 rauc-qemux86-64 rauc-qemuarm64 "$(prod_keys_overlay)")" \
        "bitbake -p" "enables multiple RAUC reference profiles" "enable at most one."

    expect_failure "invalid container profile" \
        "$(compose qemux86-64 containers "$(write_overlay neg-ctr 'YOCTOKIT_CONTAINER_PROFILE = "docker-bogus"')")" \
        "bitbake -p" "got 'docker-bogus'."

    expect_failure "unsafe IMAGE_FEATURES in production" \
        "$(compose qemux86-64 "$(write_overlay neg-unsafe 'IMAGE_FEATURES:append = " allow-empty-password"')")" \
        "bitbake -n yoctokit-image-minimal" "IMAGE_FEATURES contains 'allow-empty-password', which is not allowed in production images"

    expect_failure "committed dev feature" \
        "$(compose qemux86-64 "$(write_overlay neg-devfeat 'YOCTOKIT_FEATURES += "dev"')")" \
        "bitbake -p" "The 'dev' feature must not be listed in YOCTOKIT_FEATURES"

    # bitbake -R parses after local.conf and the distro (yoctokit-base.inc), so
    # the feature is added after dispatch.
    printf 'YOCTOKIT_FEATURES += "ssh"\n' >"${WORK_DIR}/late-feature.conf"
    expect_failure "late YOCTOKIT_FEATURES after yoctokit-base.inc" \
        "$(compose qemux86-64)" \
        'bitbake -R "$W/late-feature.conf" -p' "YoctoKit feature 'ssh' is listed in YOCTOKIT_FEATURES but was never loaded"

    expect_failure "production rauc without keyring" \
        "$(compose qemux86-64 rauc-qemux86-64 "$(write_overlay neg-nokeyring 'YOCTOKIT_RAUC_KEYRING = ""')")" \
        "bitbake -p" "YOCTOKIT_RAUC_KEYRING is not set. Production RAUC builds need a keyring"
}

tier1() {
    local phase="${1:-all}"
    setup_work_dir
    generate_fixtures
    case "$phase" in
        all)
            parse_matrix
            env_assertions
            check_layer_core
            check_layer_dynamic
            negative_checks
            ;;
        parse-matrix)
            parse_matrix
            ;;
        env-negative)
            env_assertions
            negative_checks
            ;;
        check-layer-core)
            check_layer_core
            ;;
        check-layer-dynamic)
            check_layer_dynamic
            ;;
        *)
            die "unknown Tier 1 phase: ${phase} (expected: all, parse-matrix, env-negative, check-layer-core, check-layer-dynamic)"
            ;;
    esac
    log "Tier 1 (${phase}) passed"
}

run_parse() {
    if [[ "${YOCTOKIT_VALIDATE_SKIP_TIER0:-0}" != "1" ]]; then
        run_ci
    fi
    tier1 "${tier1_phase}"
}

# ---------------------------------------------------------------- Tier 2 ---

write_guest_helper() {
    cat >"${WORK_DIR}/guest.py" <<'PY'
"""Minimal SSH helper for driving QEMU guests during Tier 2 qualification."""
import subprocess
import sys
import time

key, port, action = sys.argv[1:4]
args = sys.argv[4:]
base = [
    "ssh", "-i", key, "-p", port,
    "-o", "StrictHostKeyChecking=no", "-o", "UserKnownHostsFile=/dev/null",
    "-o", "LogLevel=ERROR", "-o", "ConnectTimeout=5", "-o", "BatchMode=yes",
    "root@127.0.0.1",
]


def run(cmd, stdin=None, timeout=300):
    return subprocess.run(base + [cmd], stdin=stdin, capture_output=True,
                          text=stdin is None, timeout=timeout, check=False)


if action == "wait":
    deadline = time.monotonic() + float(args[0] if args else 600)
    while time.monotonic() < deadline:
        try:
            if run("true", timeout=15).returncode == 0:
                sys.exit(0)
        except subprocess.TimeoutExpired:
            pass
        time.sleep(3)
    sys.exit("guest: SSH did not come up on 127.0.0.1:%s" % port)
elif action == "run":
    proc = run(args[0])
    sys.stdout.write(proc.stdout)
    sys.stderr.write(proc.stderr)
    sys.exit(proc.returncode)
elif action == "push":
    with open(args[0], "rb") as src:
        proc = run("cat > %s" % args[1], stdin=src)
    if proc.returncode != 0:
        sys.stderr.write((proc.stderr or b"").decode(errors="replace"))
    sys.exit(proc.returncode)
sys.exit("guest: unknown action %s" % action)
PY
}

GUEST_PORT=""

guest() {
    python3 "${WORK_DIR}/guest.py" "${WORK_DIR}/guest_id" "$GUEST_PORT" "$@"
}

guest_wait() {
    guest wait "${1:-600}"
}

# assert_guest DESCRIPTION COMMAND PATTERN... (each grep -E pattern must match)
assert_guest() {
    local desc="$1" cmd="$2" out pat
    shift 2
    out="$(guest run "$cmd")" || { printf '%s\n' "$out" >&2; die "guest command failed (${desc}): ${cmd}"; }
    for pat in "$@"; do
        grep -Eq -- "$pat" <<<"$out" || {
            printf '%s\n' "$out" >&2
            die "guest check failed (${desc}): expected /${pat}/"
        }
    done
}

assert_no_ip_cmdline() {
    local out
    out="$(guest run "cat /proc/cmdline")" || die "cannot read /proc/cmdline"
    if grep -Eq '(^| )ip=' <<<"$out"; then
        die "/proc/cmdline must not carry ip= (got: ${out})"
    fi
}

assert_dhcp() {
    assert_guest "networkd DHCP" "networkctl status --no-pager eth0 2>/dev/null || networkctl status --no-pager" \
        "80-wired\.network" "configured" "DHCP"
}

guest_boot_id() {
    guest run "cat /proc/sys/kernel/random/boot_id"
}

# guest_reboot [TIMEOUT_SECONDS]: default 360s; slow TCG guests need more.
guest_reboot() {
    local timeout="${1:-360}" before after i
    before="$(guest_boot_id)"
    guest run "systemctl reboot" >/dev/null 2>&1 || true
    for ((i = 0; i < timeout / 3; i++)); do
        sleep 3
        after="$(guest_boot_id 2>/dev/null)" || continue
        [[ -n "$after" && "$after" != "$before" ]] && return 0
    done
    die "guest did not reboot"
}

stop_guest() {
    guest run "systemctl poweroff" >/dev/null 2>&1 || true
    terminate_qemu_procs 120
}

next_port() {
    python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1]); s.close()'
}

# exec_new_pgrp CMD...: exec CMD as a new session/process-group leader so
# cleanup can signal the whole tree via kill -- -PID.
exec_new_pgrp() {
    if command -v setsid >/dev/null 2>&1; then
        exec setsid "$@"
    fi
    exec python3 -c 'import os, sys; os.setsid(); os.execvp(sys.argv[1], sys.argv[1:])' "$@"
}

# start_run_qemu LOGNAME CONFIG [run-qemu args...]
start_run_qemu() {
    local name="$1" config="$2"
    shift 2
    GUEST_PORT="$(next_port)"
    (cd "$REPO_ROOT" && exec_new_pgrp env KAS_IMAGE_VERSION="$KAS_IMAGE_VERSION_PIN" "$RUN_QEMU_BIN" --container \
        --kas-file "$config" --ssh-port "$GUEST_PORT" --headless "$@") \
        >"${WORK_DIR}/${name}.log" 2>&1 &
    QEMU_PIDS+=("$!")
}

# start_wic_qemu LOGNAME CONFIG WIC_REL [GUEST_ARCH] [MODE]: boots a scratch
# .wic (path relative to the repo root) under runqemu with persistent writes.
# GUEST_ARCH defaults to x86_64; MODE is ovmf (default, UEFI) or uboot
# (QB_DEFAULT_BIOS from the .qemuboot.conf).
start_wic_qemu() {
    local name="$1" config="$2" wic_rel="$3" arch="${4:-x86_64}" boot_mode="${5:-ovmf}"
    local inner kvm=() kvm_arg="" cidfile runtime boot_args
    case "$boot_mode" in
        ovmf) boot_args="wic ovmf" ;;
        uboot) boot_args="wic" ;;
        *) die "start_wic_qemu: unknown mode '${boot_mode}' (expected ovmf or uboot)" ;;
    esac
    GUEST_PORT="$(next_port)"
    if [[ -r /dev/kvm && -w /dev/kvm && "$(uname -m)" == "$arch" ]]; then
        kvm=(--kvm)
        kvm_arg="kvm"
    fi
    printf -v inner '%s QB_SLIRP_OPT=%q runqemu "${R}/%s.qemuboot.conf" %s slirp nographic %s' \
        "$(kas_root_expr)" "-netdev user,id=net0,hostfwd=tcp::${GUEST_PORT}-:22" "${wic_rel%.wic}" "$boot_args" "$kvm_arg"
    runtime="-p 127.0.0.1:${GUEST_PORT}:${GUEST_PORT}"
    cidfile="${WORK_DIR}/${name}.cid"
    rm -f "$cidfile"
    if [[ "$cidfile" != *[[:space:]]* ]]; then
        runtime+=" --cidfile ${cidfile}"
        QEMU_CIDFILES+=("$cidfile")
    fi
    (cd "$REPO_ROOT" && exec_new_pgrp env KAS_IMAGE_VERSION="$KAS_IMAGE_VERSION_PIN" "$KAS_BIN" --container \
        --dev "${kvm[@]}" --runtime-args "$runtime" \
        shell "$config" -- -c "$inner") >"${WORK_DIR}/${name}.log" 2>&1 &
    QEMU_PIDS+=("$!")
}

build_targets() {
    local mode=()
    if [[ "$1" == "--dev" ]]; then
        mode=(--dev)
        shift
    fi
    local config="$1"
    shift
    log "Tier 2: build $* (${config})"
    kas_shell "${mode[@]}" "$config" "bitbake $*"
}

qualify_qemuarm64() {
    local cfg="$1" key1 key2 key3
    log "Tier 2: qemuarm64 ssh + ro-rootfs with persistent data disk"
    truncate -s 64M "${WORK_DIR}/data.img"
    mkfs.ext4 -q -F -L data "${WORK_DIR}/data.img"

    start_run_qemu arm-data1 "$cfg" --machine qemuarm64 --data-disk "${WORK_DIR}/data.img"
    guest_wait
    assert_no_ip_cmdline
    assert_dhcp
    assert_guest "ssh login" "id -u" "^0$"
    assert_guest "/data mounted" "mountpoint -q /data && awk '\$2 == \"/data\" { print \$1, \$3 }' /proc/mounts" "ext4"
    assert_guest "host keys on /data/ssh" "ls /data/ssh" "ssh_host_.*_key"
    key1="$(guest run "cat /data/ssh/ssh_host_*_key.pub")"
    stop_guest

    start_run_qemu arm-data2 "$cfg" --machine qemuarm64 --data-disk "${WORK_DIR}/data.img"
    guest_wait
    key2="$(guest run "cat /data/ssh/ssh_host_*_key.pub")"
    [[ -n "$key1" && "$key1" == "$key2" ]] || die "SSH host key not reused from /data/ssh across reboot"
    stop_guest

    log "Tier 2: qemuarm64 stateless boot without data disk (30s timeout fallback)"
    start_run_qemu arm-stateless "$cfg" --machine qemuarm64 --snapshot
    guest_wait 900
    assert_guest "data.mount gave up" "systemctl show -p ActiveState data.mount" "ActiveState=(inactive|failed)"
    assert_guest "30s timeout drop-in" "cat /usr/lib/systemd/system/dev-disk-by*.device.d/10-yoctokit-timeout.conf" "JobRunningTimeoutSec=30s"
    assert_guest "system reached multi-user" \
        'i=0; while [ "$i" -lt 120 ]; do if systemctl is-active -q multi-user.target; then echo active; exit 0; fi; sleep 1; i=$((i+1)); done; systemctl is-active multi-user.target || true; systemctl list-jobs --no-pager || true; systemctl --failed --no-pager || true; exit 1' \
        "^active$"
    key3="$(guest run "cat /run/ssh/ssh_host_*_key.pub 2>/dev/null || cat /etc/ssh/ssh_host_*_key.pub")"
    [[ "$key3" != "$key1" ]] || die "stateless boot unexpectedly reused persistent host keys"
    stop_guest
}

qualify_qemux86_base() {
    local cfg="$1"
    log "Tier 2: qemux86-64 base boot"
    start_run_qemu x86-base "$cfg" --machine qemux86-64 --snapshot
    guest_wait
    assert_guest "systemd is PID 1" "cat /proc/1/comm" "^systemd$"
    assert_no_ip_cmdline
    assert_dhcp
    stop_guest
}

rauc_slot() {
    guest run "rauc status --output-format=shell" | sed -n "s/^RAUC_SYSTEM_BOOTED_BOOTNAME=//p" | tr -d "'\""
}

qualify_rauc() {
    local cfg="$1" wic_rel="${WORK_REL}/scratch/${SCRATCH_WIC}" slot
    log "Tier 2: qemux86-64 RAUC A/B (dev) on a scratch .wic copy"
    kas_shell --dev "$cfg" '
        set -e
        deploy=$(bitbake-getvar --value DEPLOY_DIR_IMAGE)
        link=$(bitbake-getvar -r yoctokit-image-minimal --value IMAGE_LINK_NAME)
        blink=$(bitbake-getvar -r yoctokit-update-bundle --value BUNDLE_LINK_NAME)
        mkdir -p "$W/scratch"
        cp -L "$deploy/$link.wic" "$W/scratch/'"${SCRATCH_WIC}"'"
        cp -L "$deploy/$link.qemuboot.conf" "$W/scratch/'"${SCRATCH_WIC%.wic}"'.qemuboot.conf"
        python3 - "$deploy" "$W/scratch/'"${SCRATCH_WIC%.wic}"'.qemuboot.conf" "'"${SCRATCH_WIC%.wic}"'" <<"PYEOF"
import configparser, os, sys
deploy, conf, link = sys.argv[1:4]
cp = configparser.ConfigParser()
cp.optionxform = str
cp.read(conf)
bsp = cp["config_bsp"]
for k in ("staging_bindir_native", "staging_dir_host", "staging_dir_native", "uninative_loader"):
    v = bsp.get(k)
    if v and not os.path.isabs(v):
        bsp[k] = os.path.normpath(os.path.join(deploy, v))
bsp["image_link_name"] = link
with open(conf, "w") as f:
    cp.write(f)
PYEOF
        cp -a "$deploy"/ovmf* "$W/scratch/"
        cp -L "$deploy/$blink.raucb" "$W/update.raucb"
        bitbake -c addto_recipe_sysroot rauc-native
        oe-run-native rauc-native rauc resign \
            --cert="$W/test-ca/test-cert.pem" --key="$W/test-ca/test-key.pem" \
            --no-verify \
            "$W/update.raucb" "$W/untrusted.raucb"'

    start_wic_qemu rauc-1 "$cfg" "$wic_rel"
    guest_wait
    assert_guest "partition layout" "awk '\$4 ~ /^vda[0-9]+\$/ { print \$4 }' /proc/partitions" "^vda1$" "^vda2$" "^vda3$" "^vda4$"
    assert_guest "grubenv present" "ls -l /boot/efi/EFI/BOOT/grubenv" "grubenv"
    assert_guest "grubenv writable (A)" "grub-editenv /boot/efi/EFI/BOOT/grubenv set YK_PROBE=A && grub-editenv /boot/efi/EFI/BOOT/grubenv list" "YK_PROBE=A"
    [[ "$(rauc_slot)" == "A" ]] || die "expected initial boot from slot A"

    log "Tier 2: untrusted bundle is rejected"
    guest push "${WORK_DIR}/untrusted.raucb" /data/rogue-bundle.raucb || die "cannot upload untrusted bundle"
    local reject_out
    if reject_out="$(guest run "rauc install /data/rogue-bundle.raucb 2>&1" 2>&1)"; then
        die "rauc accepted a bundle signed by an untrusted CA"
    fi
    if ! grep -Eiq "$SIG_REJECT_RE" <<<"$reject_out"; then
        printf '%s\n' "$reject_out" >&2
        die "untrusted bundle failed without a signature verification diagnostic"
    fi
    guest run "rm -f /data/rogue-bundle.raucb" >/dev/null 2>&1 || true

    log "Tier 2: rauc install -> slot B -> mark-good"
    guest push "${WORK_DIR}/update.raucb" /data/update.raucb || die "cannot upload bundle"
    assert_guest "rauc install" "rauc install /data/update.raucb" "Installing .*succeeded|succeeded"
    guest_reboot
    slot="$(rauc_slot)"
    [[ "$slot" == "B" ]] || die "expected slot B after install, got '${slot}'"
    assert_guest "grubenv writable (B)" "grub-editenv /boot/efi/EFI/BOOT/grubenv set YK_PROBE=B && grub-editenv /boot/efi/EFI/BOOT/grubenv list" "YK_PROBE=B"
    assert_guest "rauc-mark-good succeeded" "systemctl show -p Result --value rauc-mark-good.service" "^success$"
    assert_guest "booted slot B marked good" \
        "rauc status --detailed | awk '{gsub(/\033\[[0-9;]*m/, \"\")} /booted/{f=1} f&&/bootname:/{print} f&&/boot status:/{print; exit}'" \
        "bootname: B" "boot status: good"
    assert_guest "B marked good" "grub-editenv /boot/efi/EFI/BOOT/grubenv list" "^B_OK=1$" "^B_TRY=0$"

    log "Tier 2: grubenv persists across cold reboot"
    stop_guest
    start_wic_qemu rauc-2 "$cfg" "$wic_rel"
    guest_wait
    assert_guest "grubenv after cold boot" "grub-editenv /boot/efi/EFI/BOOT/grubenv list" "^YK_PROBE=B$" "^ORDER=B A$"
    [[ "$(rauc_slot)" == "B" ]] || die "expected slot B after cold reboot"

    log "Tier 2: simulated failed boot falls back to slot A"
    guest run "grub-editenv /boot/efi/EFI/BOOT/grubenv set B_TRY=1 B_OK=0" >/dev/null \
        || die "cannot simulate failed boot"
    guest_reboot
    slot="$(rauc_slot)"
    [[ "$slot" == "A" ]] || die "expected fallback to slot A, got '${slot}'"
    stop_guest
}

qualify_rauc_arm64() {
    local cfg="$1" wic_rel="${WORK_REL}/scratch-arm64/${SCRATCH_WIC_ARM64}" slot reject_out
    local env_file=/boot/uboot/uboot.env
    log "Tier 2: qemuarm64 RAUC A/B (U-Boot, dev) on a scratch .wic copy"
    kas_shell --dev "$cfg" '
        set -e
        deploy=$(bitbake-getvar --value DEPLOY_DIR_IMAGE)
        link=$(bitbake-getvar -r yoctokit-image-minimal --value IMAGE_LINK_NAME)
        blink=$(bitbake-getvar -r yoctokit-update-bundle --value BUNDLE_LINK_NAME)
        mkdir -p "$W/scratch-arm64"
        cp -L "$deploy/$link.wic" "$W/scratch-arm64/'"${SCRATCH_WIC_ARM64}"'"
        cp -L "$deploy/$link.qemuboot.conf" "$W/scratch-arm64/'"${SCRATCH_WIC_ARM64%.wic}"'.qemuboot.conf"
        python3 - "$deploy" "$W/scratch-arm64/'"${SCRATCH_WIC_ARM64%.wic}"'.qemuboot.conf" "'"${SCRATCH_WIC_ARM64%.wic}"'" <<"PYEOF"
import configparser, os, sys
deploy, conf, link = sys.argv[1:4]
cp = configparser.ConfigParser()
cp.optionxform = str
cp.read(conf)
bsp = cp["config_bsp"]
for k in ("staging_bindir_native", "staging_dir_host", "staging_dir_native", "uninative_loader"):
    v = bsp.get(k)
    if v and not os.path.isabs(v):
        bsp[k] = os.path.normpath(os.path.join(deploy, v))
bsp["image_link_name"] = link
with open(conf, "w") as f:
    cp.write(f)
PYEOF
        cp -L "$deploy/u-boot.bin" "$W/scratch-arm64/u-boot.bin"
        cp -L "$deploy/$blink.raucb" "$W/update-arm64.raucb"
        bitbake -c addto_recipe_sysroot rauc-native
        oe-run-native rauc-native rauc resign \
            --cert="$W/test-ca/test-cert.pem" --key="$W/test-ca/test-key.pem" \
            --no-verify \
            "$W/update-arm64.raucb" "$W/untrusted-arm64.raucb"'

    start_wic_qemu rauc-arm-1 "$cfg" "$wic_rel" aarch64 uboot
    guest_wait 900
    assert_guest "partition layout" "awk '\$4 ~ /^vda[0-9]+\$/ { print \$4 }' /proc/partitions" "^vda1$" "^vda2$" "^vda3$" "^vda4$"
    assert_guest "uboot.env present" "ls -l ${env_file}" "uboot\.env"
    assert_guest "uboot.env writable (A)" "fw_setenv YK_PROBE A && fw_printenv YK_PROBE" "^YK_PROBE=A$"
    [[ "$(rauc_slot)" == "A" ]] || die "expected initial boot from slot A"
    assert_guest "rauc compatible" "rauc status" "yoctokit-qemuarm64"

    log "Tier 2: untrusted bundle is rejected (qemuarm64)"
    guest push "${WORK_DIR}/untrusted-arm64.raucb" /data/rogue-bundle.raucb || die "cannot upload untrusted bundle"
    if reject_out="$(guest run "rauc install /data/rogue-bundle.raucb 2>&1" 2>&1)"; then
        die "rauc accepted a bundle signed by an untrusted CA"
    fi
    if ! grep -Eiq "$SIG_REJECT_RE" <<<"$reject_out"; then
        printf '%s\n' "$reject_out" >&2
        die "untrusted bundle failed without a signature verification diagnostic"
    fi
    guest run "rm -f /data/rogue-bundle.raucb" >/dev/null 2>&1 || true

    log "Tier 2: rauc install -> slot B -> mark-good (qemuarm64)"
    guest push "${WORK_DIR}/update-arm64.raucb" /data/update.raucb || die "cannot upload bundle"
    assert_guest "rauc install" "rauc install /data/update.raucb" "Installing .*succeeded|succeeded"
    guest_reboot 900
    slot="$(rauc_slot)"
    [[ "$slot" == "B" ]] || die "expected slot B after install, got '${slot}'"
    assert_guest "uboot.env writable (B)" "fw_setenv YK_PROBE B && fw_printenv YK_PROBE" "^YK_PROBE=B$"
    assert_guest "rauc-mark-good succeeded" "systemctl show -p Result --value rauc-mark-good.service" "^success$"
    assert_guest "booted slot B marked good" \
        "rauc status --detailed | awk '{gsub(/\033\[[0-9;]*m/, \"\")} /booted/{f=1} f&&/bootname:/{print} f&&/boot status:/{print; exit}'" \
        "bootname: B" "boot status: good"
    assert_guest "B marked good" "fw_printenv BOOT_B_LEFT" "^BOOT_B_LEFT=3$"

    log "Tier 2: uboot.env persists across cold reboot (qemuarm64)"
    stop_guest
    start_wic_qemu rauc-arm-2 "$cfg" "$wic_rel" aarch64 uboot
    guest_wait 900
    assert_guest "uboot.env after cold boot" "fw_printenv YK_PROBE BOOT_ORDER" "^YK_PROBE=B$" "^BOOT_ORDER=B A$"
    [[ "$(rauc_slot)" == "B" ]] || die "expected slot B after cold reboot"

    log "Tier 2: simulated failed boot falls back to slot A (qemuarm64)"
    guest run "fw_setenv BOOT_B_LEFT 0" >/dev/null || die "cannot simulate failed boot"
    guest_reboot 900
    slot="$(rauc_slot)"
    [[ "$slot" == "A" ]] || die "expected fallback to slot A, got '${slot}'"
    stop_guest
}

# ran_task OUTPUT RECIPE TASK: true if BitBake executed RECIPE:TASK
ran_task() {
    grep -Eq "Running task .*${2}\.bb:${3}\)" <<<"$1"
}

checksum_regressions() {
    local cfg="$1" out marker
    log "Tier 2: authorized_keys content change re-runs do_rootfs"
    ssh-keygen -q -t ed25519 -N "" -C yoctokit-rotated -f "${WORK_DIR}/guest_id_rotated" >/dev/null
    cat "${WORK_DIR}/guest_id_rotated.pub" >"${WORK_DIR}/authorized_keys"
    out="$(kas_shell --dev "$cfg" 'set -euo pipefail
        bitbake yoctokit-image-minimal 2>&1
        rootfs=$(bitbake-getvar -r yoctokit-image-minimal --value IMAGE_ROOTFS)
        root_home=$(bitbake-getvar -r yoctokit-image-minimal --value ROOT_HOME)
        echo "AUTHORIZED_KEYS:"
        cat "${rootfs}${root_home}/.ssh/authorized_keys"')" \
        || die "rebuild after authorized_keys change failed"
    ran_task "$out" "$IMAGE" do_rootfs || die "do_rootfs did not re-run after authorized_keys change"
    grep -Fq "yoctokit-rotated" <<<"$out" || die "rotated authorized key missing from rootfs"

    log "Tier 2: yoctokit-rauc-grub.cfg change reaches the .wic ESP"
    GRUB_CFG_BACKUP="${WORK_DIR}/grub.cfg.orig"
    cp "$GRUB_CFG" "$GRUB_CFG_BACKUP"
    marker="yoctokit-validate-marker-$$-${RANDOM}"
    printf '# %s\n' "$marker" >>"$GRUB_CFG"
    out="$(kas_shell --dev "$cfg" 'set -e
        bitbake yoctokit-image-minimal wic-tools 2>&1
        deploy=$(bitbake-getvar --value DEPLOY_DIR_IMAGE)
        link=$(bitbake-getvar -r yoctokit-image-minimal --value IMAGE_LINK_NAME)
        native=$(bitbake-getvar -r wic-tools --value RECIPE_SYSROOT_NATIVE)
        cp -L "$deploy/$link.wic" "$W/grubcheck.wic"
        PATH="$native/usr/bin:$PATH" wic cp "$W/grubcheck.wic:1/EFI/BOOT/grub.cfg" "$W/grubcheck.cfg" -n "$native"
        echo "ESP_GRUB_CFG:"; cat "$W/grubcheck.cfg"')" || die "rebuild after grub cfg change failed"
    cp "$GRUB_CFG_BACKUP" "$GRUB_CFG"
    grep -Fq "$marker" <<<"$out" || die "updated grub.cfg marker not found in the .wic ESP"

    log "Tier 2: signing key rotation re-runs do_bundle"
    openssl req -x509 -newkey rsa:4096 -nodes -days 30 \
        -subj "/CN=YoctoKit-UNOFFICIAL-DEV-ROTATED" \
        -keyout "${WORK_DIR}/dev-keys/dev-key.pem" \
        -out "${WORK_DIR}/dev-keys/dev-cert.pem" >/dev/null 2>&1
    out="$(kas_shell --dev "$cfg" 'bitbake yoctokit-update-bundle 2>&1 || exit 1
        bitbake -c addto_recipe_sysroot rauc-native >/dev/null
        deploy=$(bitbake-getvar --value DEPLOY_DIR_IMAGE)
        blink=$(bitbake-getvar -r yoctokit-update-bundle --value BUNDLE_LINK_NAME)
        oe-run-native rauc-native rauc info --no-verify --dump-cert "$deploy/$blink.raucb" 2>&1')" \
        || die "rebuild after signing key rotation failed"
    ran_task "$out" "$BUNDLE" do_bundle || die "do_bundle did not re-run after signing key rotation"
    grep -Fq "YoctoKit-UNOFFICIAL-DEV-ROTATED" <<<"$out" || die "bundle is not signed by the rotated certificate"
}

prod_negative_qa() {
    local fixture_a fixture_b
    fixture_a="$(compose qemux86-64 rauc-qemux86-64 "$(write_overlay qa-image "$(printf 'YOCTOKIT_RAUC_KEYRING = "%s"' \
        "$(bb_path dev-keys/dev-keyring.pem)")")")"
    expect_task_failure "prod do_image_qa rejects an UNOFFICIAL-DEV keyring" "$fixture_a" \
        "bitbake ${IMAGE}" \
        "ERROR: .*Task \\(.*${IMAGE}\\.bb:do_image_qa\\) failed" "\\.bb:do_bundle\\) failed" \
        "YoctoKit-UNOFFICIAL-DEV" "keyring"

    fixture_b="$(compose qemux86-64 rauc-qemux86-64 "$(write_overlay qa-bundle "$(printf 'YOCTOKIT_RAUC_KEYRING = "%s"\nRAUC_KEY_FILE = "%s"\nRAUC_CERT_FILE = "%s"' \
        "$(bb_path test-ca/tier1-test-ca.pem)" "$(bb_path dev-keys/dev-key.pem)" "$(bb_path dev-keys/dev-cert.pem)")")")"
    expect_task_failure "prod do_bundle rejects an UNOFFICIAL-DEV signer" "$fixture_b" \
        "bitbake ${BUNDLE}" \
        "ERROR: .*Task \\(.*${BUNDLE}\\.bb:do_bundle\\) failed" "\\.bb:do_image_qa\\) failed" \
        "YoctoKit-UNOFFICIAL-DEV" "cert|signing"
}

run_full() {
    run_parse

    local access arm base rauc_dev rauc_arm_dev
    access="$(guest_access_overlay)"
    arm="$(compose qemuarm64 ssh ro-rootfs "$access")"
    # SSH is the guest control channel; the base image otherwise stays default.
    base="$(compose qemux86-64 ssh "$access")"
    rauc_dev="$(compose qemux86-64 ssh rauc-qemux86-64 ro-rootfs "$(dev_keys_overlay)" "$access")"
    rauc_arm_dev="$(compose qemuarm64 ssh rauc-qemuarm64 ro-rootfs "$(dev_keys_overlay)" "$access")"

    build_targets "$arm" "$IMAGE"
    qualify_qemuarm64 "$arm"
    build_targets "$base" "$IMAGE"
    qualify_qemux86_base "$base"
    build_targets --dev "$rauc_dev" "$IMAGE" "$BUNDLE"
    qualify_rauc "$rauc_dev"
    build_targets --dev "$rauc_arm_dev" "$IMAGE" "$BUNDLE"
    qualify_rauc_arm64 "$rauc_arm_dev"
    checksum_regressions "$rauc_dev"
    prod_negative_qa

    log "Tier 2: starter template verification"
    [[ -f "$STARTER_VERIFY" ]] || die "tests/verify_starter_local.sh is missing"
    bash "$STARTER_VERIFY"
    log "Tier 2 passed"
}

# ------------------------------------------------------------------ main ---

run_mode="ci"
tier1_phase="${YOCTOKIT_TIER1_PHASE:-all}"
while [[ $# -gt 0 ]]; do
    case "$1" in
        --ci) run_mode="ci" ;;
        --parse) run_mode="parse" ;;
        --full) run_mode="full" ;;
        --phase)
            [[ $# -ge 2 ]] || die "--phase requires an argument"
            tier1_phase="$2"
            shift
            ;;
        -h|--help) usage; exit 0 ;;
        *)
            usage >&2
            die "unknown option: $1"
            ;;
    esac
    shift
done

case "$run_mode" in
    ci) run_ci ;;
    parse) run_parse ;;
    full) run_full ;;
esac
