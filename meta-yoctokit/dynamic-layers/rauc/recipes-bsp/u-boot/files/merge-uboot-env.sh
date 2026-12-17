#!/usr/bin/env bash
# Usage: merge-uboot-env.sh <defaults-file> <overrides-file> <output-file>
# Writes the compiled U-Boot default environment minus every key set in the
# overrides file, followed by the overrides file.
set -euo pipefail

if [ "$#" -ne 3 ]; then
    echo "usage: $0 <defaults-file> <overrides-file> <output-file>" >&2
    exit 2
fi
defaults=$1
overrides=$2
output=$3

if [ ! -s "$defaults" ]; then
    echo "merge-uboot-env: missing or empty defaults file: $defaults" >&2
    exit 1
fi

keys=$(sed -n 's/^\([^=#][^=]*\)=.*/\1/p' "$overrides")
MERGE_KEYS=$keys awk '
    BEGIN { n = split(ENVIRON["MERGE_KEYS"], k, "\n"); for (i = 1; i <= n; i++) drop[k[i]] = 1 }
    { key = $0; sub(/=.*/, "", key); if (!(index($0, "=") && key in drop)) print }
' "$defaults" > "$output"
cat "$overrides" >> "$output"
