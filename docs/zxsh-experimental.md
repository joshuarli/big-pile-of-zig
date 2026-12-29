# Experimental Linux ZXSH

Rust XSH remains the production default. This bundle is for opt-in trials on
Linux x86-64-v3 with AES, PCLMUL and ADX. Use isolated copies of fleet
repositories. Unsupported operations and behavioral gaps remain.

### Try the current prerelease

The [f95f0d40 prerelease](https://github.com/joshuarli/big-pile-of-zig/releases/tag/zxsh-experimental-f95f0d4047e7d72aabe1813d836346b7701e498c) is unsigned. Use this trusted digest and the two pinned revisions to verify the downloaded archive before running it. Its release notes give the qualification results, the known issues and the cases that were not measured.

~~~sh
tag=zxsh-experimental-f95f0d4047e7d72aabe1813d836346b7701e498c
archive="$tag-x86_64-linux-musl.tar.gz"
gh release download "$tag" --repo joshuarli/big-pile-of-zig --pattern "$archive"
python3 -I scripts/zxsh-experimental.py unpack "$archive" ./zxsh-trial \
  --sha256 635a23e4bd7f023c34ad050e6828c115ad929490900019ec2463cc0a378ecf92 \
  --revision f95f0d4047e7d72aabe1813d836346b7701e498c \
  --xsh b29303014216eda9e3ec3625f37d1b89d9003c34
~~~

The [qualification receipt](evidence/zxsh-experimental-f95f0d40.json) records
the prepublication archive proof, including the original Repomod wrapper
failure and successful replay of the unchanged validator. It does not claim
new full native parity.

For the unchanged Buildlib comparison, use a disposable checkout at
`27b1edeac487e88a971552f7f458ea6c3d38c63a`. Set `trial` to the absolute
path of the unpacked directory. The Rust products remain the reference.

~~~sh
mkdir -p .work/tmp
sh bootstrap/xsh-products "$PWD/.work/tmp/rust.json" > .work/tmp/rust.env
. .work/tmp/rust.env
TMPDIR="$PWD/.work/tmp" "$XSH" scripts/compare_zxsh.xsh -- \
  "$XSH" "$XSHT" "$trial/zxsh" "$trial/zxsht"
~~~

The comparison reports the old exception list as stale (`GONE`) and exits 1
when those entries remain. Its measured 579/579 cases and 10/10 commands
apply to that pinned Buildlib revision, not a later consumer. The live
Buildlib trial pin is a separate decision.

### Build another version

Build from a clean, dedicated checkout at a fixed commit. Keep it unchanged
throughout the build. The [qualification gate](commands.md) exercises test
fixtures. The distribution uses ReleaseSafe musl executables with native
fixture overrides disabled. Exercise the unpacked tools on unchanged
Buildlib and Repomod before sharing a digest. Keep both results with the
source revision, qualification receipts and archive digest.

~~~sh
./zig build zxsh-experimental -Dzxsh-source-revision="$(git rev-parse HEAD)"
~~~

`zxsh --version` then names that commit, as in `xsh 0.0.1 (REVISION)`.
Buildlib's packaging script reads it there. Without the option it prints
`xsh 0.0.1`.

The build prints the SHA-256 and archive path under
`zig-out/experimental/`. The full source commit versions the archive.
Its manifest records the XSH target, compiler version, build settings and
three tool hashes. Never replace an existing version with different bytes.

Obtain the archive SHA-256 and both full commits from a trusted release
record independently of the archive. These archives are unsigned. Verification
requires the trusted digest before decompression and checks each member
against its manifest before writing to a new directory.

~~~sh
python3 -I scripts/zxsh-experimental.py unpack "$archive" "$trial" \
  --sha256 "$sha256" --revision "$bpoz_commit" --xsh "$xsh_commit"
"$trial/zxsh" script.xsh
"$trial/zxsht" test tests/example.xsh
~~~

Use the explicit tool paths. Keep the helper beside them and leave the
production PATH, bootstrap locks and fleet pins unchanged.
