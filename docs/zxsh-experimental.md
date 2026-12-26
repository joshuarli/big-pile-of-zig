# Experimental Linux ZXSH

Rust XSH remains the production default. This bundle is for opt-in trials on
Linux x86-64-v3 with AES, PCLMUL and ADX. Use isolated copies of fleet
repositories. Unsupported operations and behavioral gaps remain.

### Try the current prerelease

The [a181c6c5 prerelease](https://github.com/joshuarli/big-pile-of-zig/releases/tag/zxsh-experimental-a181c6c533ca01670d416c38ce95169d5c96f65a) is unsigned. Use this trusted digest and the two pinned revisions to verify the downloaded archive before running it. Its release notes give the qualification results, the known issues and the cases that were not measured.

~~~sh
tag=zxsh-experimental-a181c6c533ca01670d416c38ce95169d5c96f65a
archive="$tag-x86_64-linux-musl.tar.gz"
gh release download "$tag" --repo joshuarli/big-pile-of-zig --pattern "$archive"
python3 -I scripts/zxsh-experimental.py unpack "$archive" ./zxsh-trial \
  --sha256 76842e1ab05aa34781538bfecd6e432d086bb505b60ec0f5206249375eb57d42 \
  --revision a181c6c533ca01670d416c38ce95169d5c96f65a \
  --xsh 6aa5a740ab1fb218bad6ec161c96edbfda9d99c8
~~~

From an isolated Buildlib checkout with its test environment active, set
`trial` to the absolute path of the unpacked directory and select ZXSH
for one invocation.

~~~sh
PYTHONPATH=src python3 benchmarks/xsh_check.py --runtime zxsh --area all \
  --xsh "$trial/zxsh" --xsht "$trial/zxsht"
~~~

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
