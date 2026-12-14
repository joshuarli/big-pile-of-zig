#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
LOCK="$ROOT/.github/tools.lock.json"

OS=$(uname -s)
ARCH=$(uname -m)
case "$OS:$ARCH" in
    Linux:x86_64)
        TRIPLE="x86_64-unknown-linux-musl"
        MUSL_ARCH="x86_64"
        ;;
    Linux:aarch64|Linux:arm64)
        TRIPLE="aarch64-unknown-linux-musl"
        MUSL_ARCH="aarch64"
        ;;
    Darwin:arm64|Darwin:aarch64)
        TRIPLE="aarch64-apple-darwin"
        MUSL_ARCH=""
        ;;
    *)
        echo "fetch-rustls-python: unsupported host $OS $ARCH" >&2
        exit 2
        ;;
esac

META=$(python3 - "$LOCK" "$TRIPLE" <<'PY'
import json, sys
lock = json.load(open(sys.argv[1], encoding="utf-8"))
cp = lock["tools"]["cpython"]
asset = cp["assets"][sys.argv[2]]
print(cp["repository"])
print(cp["tag"])
print(asset["name"])
print(asset["sha256"])
print(asset["size"])
PY
)
REPO=$(printf '%s\n' "$META" | sed -n '1p')
TAG=$(printf '%s\n' "$META" | sed -n '2p')
NAME=$(printf '%s\n' "$META" | sed -n '3p')
SHA=$(printf '%s\n' "$META" | sed -n '4p')
SIZE=$(printf '%s\n' "$META" | sed -n '5p')

DEST="$ROOT/.work/tools/cpython/$SHA"
LAUNCHER="$DEST/python3.15"

if [ -x "$LAUNCHER" ] && "$LAUNCHER" -I -c "import ssl, sys; sys.exit(0 if ssl.OPENSSL_VERSION.startswith('Rustls ') else 1)" 2>/dev/null; then
    printf '%s\n' "$LAUNCHER"
    exit 0
fi

mkdir -p "$DEST"
ARCHIVE="$DEST/$NAME"

if [ ! -f "$ARCHIVE" ]; then
    if [ -f "$ROOT/.work/tmp/rustls-python/$NAME" ]; then
        cp "$ROOT/.work/tmp/rustls-python/$NAME" "$ARCHIVE"
    else
        gh release download "$TAG" --repo "$REPO" --pattern "$NAME" --dir "$DEST" --clobber
    fi
fi

ACTUAL_SIZE=$(wc -c < "$ARCHIVE" | tr -d ' ')
if [ "$ACTUAL_SIZE" != "$SIZE" ]; then
    echo "fetch-rustls-python: $NAME size mismatch (got $ACTUAL_SIZE, expected $SIZE)" >&2
    rm -f "$ARCHIVE"
    exit 1
fi
printf '%s  %s\n' "$SHA" "$ARCHIVE" | sha256sum -c - >/dev/null

rm -rf "$DEST/python"
mkdir -p "$DEST/python"
tar -xJf "$ARCHIVE" -C "$DEST/python" --strip-components=1

if "$DEST/python/bin/python3.15" -I -c "import ssl, sys; sys.exit(0 if ssl.OPENSSL_VERSION.startswith('Rustls ') else 1)" 2>/dev/null; then
    ln -sf "$DEST/python/bin/python3.15" "$LAUNCHER"
elif [ -n "$MUSL_ARCH" ]; then
    LOADER="$DEST/python/bin/ld-musl-${MUSL_ARCH}.so.1"
    if [ -x "$ROOT/.work/tmp/rustls-python/python/bin/ld-musl-${MUSL_ARCH}.so.1" ]; then
        cp "$ROOT/.work/tmp/rustls-python/python/bin/ld-musl-${MUSL_ARCH}.so.1" "$LOADER"
    else
        APK_DIR=$(mktemp -d "$DEST/musl-apk.XXXXXX")
        trap 'rm -rf "$APK_DIR"' EXIT
        APK_NAME=$(curl -fsSL "https://dl-cdn.alpinelinux.org/alpine/latest-stable/main/${MUSL_ARCH}/" \
            | grep -o "musl-[0-9][^\"]*\.apk" | head -n 1)
        curl -fsSL "https://dl-cdn.alpinelinux.org/alpine/latest-stable/main/${MUSL_ARCH}/${APK_NAME}" -o "$APK_DIR/musl.apk"
        tar -xzf "$APK_DIR/musl.apk" -C "$APK_DIR" "lib/ld-musl-${MUSL_ARCH}.so.1" 2>/dev/null
        cp "$APK_DIR/lib/ld-musl-${MUSL_ARCH}.so.1" "$LOADER"
        rm -rf "$APK_DIR"
        trap - EXIT
    fi
    chmod 0755 "$LOADER"
    cat > "$LAUNCHER" <<EOF
#!/bin/sh
DIR=\$(CDPATH= cd -- "\$(dirname -- "\$0")" && pwd)
exec "\$DIR/python/bin/ld-musl-${MUSL_ARCH}.so.1" --library-path "\$DIR/python/lib" "\$DIR/python/bin/python3.15" "\$@"
EOF
    chmod 0755 "$LAUNCHER"
else
    ln -sf "$DEST/python/bin/python3.15" "$LAUNCHER"
fi

"$LAUNCHER" -I -c "import ssl; assert ssl.OPENSSL_VERSION.startswith('Rustls '), ssl.OPENSSL_VERSION"
printf '%s\n' "$LAUNCHER"
