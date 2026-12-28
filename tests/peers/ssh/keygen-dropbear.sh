#!/bin/sh
# Generate the pinned peer's disposable keys as the invoking host user.
# Dropbear 2026.91 creates both the private key and .pub with mode 0600.
set -eu

if [ "$#" -ne 3 ]; then
    printf '%s\n' 'usage: keygen-dropbear.sh IMAGE KEY_DIRECTORY KEY_NAME' >&2
    exit 2
fi
image=$1
keys=$2
key=$3
case "$key" in ''|*/*|.|..) exit 2 ;; esac
uid=$(id -u)
gid=$(id -g)

timeout 120 docker run --rm --user "$uid:$gid" --entrypoint dropbearkey \
    -v "$keys:/keys" "$image" -t ed25519 -f "/keys/$key"

# Keep both private and public files at the donor's restrictive mode.
# The client must read the public file before connecting; the server reads
# the private file only inside the disposable peer container.
for file in "$keys/$key" "$keys/$key.pub"; do
    test -f "$file" && test ! -L "$file" && test -s "$file" && test -r "$file" || exit 1
    case "$(uname -s)" in
        Linux) metadata=$(stat -c '%u:%a' "$file") ;;
        Darwin) metadata=$(stat -f '%u:%Lp' "$file") ;;
        *) printf '%s\n' 'dropbear-keygen: unsupported host metadata' >&2; exit 1 ;;
    esac
    if [ "$metadata" != "$uid:600" ]; then
        printf 'dropbear-keygen: unexpected owner/mode for %s: %s\n' "$(basename "$file")" "$metadata" >&2
        exit 1
    fi
    printf 'dropbear-keygen: %s owner/mode %s verified\n' "$(basename "$file")" "$metadata"
done
