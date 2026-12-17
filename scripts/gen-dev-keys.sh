#!/usr/bin/env bash
# Generate an UNOFFICIAL development signing key, certificate and keyring.
set -euo pipefail

usage() {
    printf 'Usage: gen-dev-keys.sh [--out-dir keys] [--force]\n'
}

die() {
    printf 'gen-dev-keys: error: %s\n' "$*" >&2
    exit 1
}

out_dir="keys"
force=0

while [[ $# -gt 0 ]]; do
    case "$1" in
        --out-dir)
            [[ $# -ge 2 ]] || die "--out-dir requires an argument"
            out_dir="$2"; shift ;;
        --force) force=1 ;;
        -h|--help) usage; exit 0 ;;
        *) usage >&2; die "unknown argument: $1" ;;
    esac
    shift
done

key="${out_dir}/dev-key.pem"
cert="${out_dir}/dev-cert.pem"
keyring="${out_dir}/dev-keyring.pem"

if [[ "$force" -eq 0 ]]; then
    for f in "$key" "$cert" "$keyring"; do
        if [[ -e "$f" ]]; then
            die "${f} already exists; pass --force to overwrite"
        fi
    done
fi

mkdir -p "$out_dir"
tmp_dir="$(mktemp -d "${out_dir}/.gen-dev-keys.XXXXXX")"
trap 'rm -rf "$tmp_dir"' EXIT

openssl req -x509 -newkey rsa:4096 -nodes \
    -keyout "${tmp_dir}/dev-key.pem" -out "${tmp_dir}/dev-cert.pem" \
    -days 3650 -subj "/CN=YoctoKit-UNOFFICIAL-DEV" 2>/dev/null ||
    die "openssl failed to generate the development key"
cp "${tmp_dir}/dev-cert.pem" "${tmp_dir}/dev-keyring.pem"
chmod 600 "${tmp_dir}/dev-key.pem"

mv -f "${tmp_dir}/dev-key.pem" "$key"
mv -f "${tmp_dir}/dev-cert.pem" "$cert"
mv -f "${tmp_dir}/dev-keyring.pem" "$keyring"

printf 'Generated UNOFFICIAL development keys in %s (do not use for production)\n' "$out_dir"
