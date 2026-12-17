#!/bin/sh
# Prepare persistent directories on the data partition and persist SSH host
# keys by bind-mounting them over /run/ssh. Falls back to tmpfs when the
# partition is absent.
set -eu

DATA_MOUNT="${1:-/data}"

if ! mountpoint -q "$DATA_MOUNT"; then
    exit 0
fi

mkdir -p "$DATA_MOUNT/ssh"
chmod 0700 "$DATA_MOUNT/ssh"
mkdir -p "$DATA_MOUNT/rauc"
chmod 0755 "$DATA_MOUNT/rauc"
mkdir -p /run/ssh
chmod 0700 /run/ssh

if ! mountpoint -q /run/ssh; then
    mount --bind "$DATA_MOUNT/ssh" /run/ssh
fi
