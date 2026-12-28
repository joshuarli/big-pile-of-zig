#!/bin/sh
# BPOZ-328: a user namespace alone is not the fixture's full prerequisite.
set -eu

if [ "$(uname -s):$(uname -m)" != Linux:x86_64 ] || [ "$(id -u)" -eq 0 ]; then
    printf '%s\n' 'needs_environment: this witness requires native Linux x86-64 and an ordinary user' >&2
    exit 77
fi
if ! command -v bwrap >/dev/null 2>&1; then
    printf '%s\n' 'needs_environment: bubblewrap is unavailable' >&2
    exit 77
fi
if ! command -v timeout >/dev/null 2>&1; then
    printf '%s\n' 'needs_environment: a bounded timeout command is unavailable' >&2
    exit 77
fi

# Exercise the complete namespace and mount shape of the retained test. All
# mounts and the loopback setup are confined to the new disposable namespaces.
# No host capabilities, sysctls, user mapping, or container settings are changed.
status=0
detail=$(timeout 10s bwrap --ro-bind / / --tmpfs /home --tmpfs /root \
    --tmpfs /run/user --tmpfs /tmp --dev /dev --proc /proc --clearenv \
    --unshare-all --die-with-parent -- /bin/sh -eu -c 'test -d /run/user' 2>&1) || status=$?
if [ "$status" -eq 0 ]; then
    printf '%s\n' 'capable: bubblewrap full namespace/mount shape succeeded; actual reference test still required'
    exit 0
fi
printf '%s\n' "$detail" >&2
case "$detail" in
    *"bwrap:"*"Operation not permitted"*|*"bwrap:"*"Permission denied"*|*"bwrap:"*"No permissions to create a new namespace"*|*"bwrap:"*"user namespaces"*"not supported"*)
        printf '%s\n' 'needs_environment: full bubblewrap namespace/mount shape unavailable' >&2
        exit 77 ;;
esac
printf 'failure: bubblewrap full namespace/mount shape exited %s\n' "$status" >&2
exit 1
