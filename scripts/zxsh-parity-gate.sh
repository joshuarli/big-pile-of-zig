#!/bin/sh
set -eu

case "$(uname -s):$(uname -m)" in
    Linux:x86_64) ;;
    *) exec python3 -I ./scripts/zxsh-parity.py "$@" ;;
esac

if [ -z "${ZXSH_PARITY_FIXTURE_CONTAINER:-}" ]; then
    printf '%s\n' 'zxsh-parity: set ZXSH_PARITY_FIXTURE_CONTAINER to the pinned Linux fixture container (see docs/commands.md)' >&2
    exit 2
fi

exec "${DOCKER:-docker}" exec --user "$(id -u):$(id -g)" --workdir "$(pwd -P)" \
    --env HOME=/home/compat \
    --env "XSH_REPO=${XSH_REPO:-$HOME/repos/laputa-systems/xsh}" \
    --env "ZXSH_PARITY_EXECUTION=linux-x86-64-fixture:$ZXSH_PARITY_FIXTURE_CONTAINER" \
    "$ZXSH_PARITY_FIXTURE_CONTAINER" sh -ec '
        test "$(id -u)" -ne 0 || { echo "zxsh-parity: the Linux fixture gate requires a non-root user" >&2; exit 2; }
        git -C "$XSH_REPO" rev-parse --git-dir >/dev/null
        python3.15 -I -c "import ssl; assert ssl.OPENSSL_VERSION.startswith(\"Rustls \"), ssl.OPENSSL_VERSION"
        openssl version >/dev/null
        umask 0022  # as recorded with the reference; not every Docker sets it for exec
        mkdir -p .work
        exec flock .work/zxsh-parity-fixture.lock python3 -I ./scripts/zxsh-parity.py "$@"
    ' zxsh-parity "$@"
