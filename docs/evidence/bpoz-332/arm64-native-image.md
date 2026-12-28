# BPOZ-332 native image proof, ARM64

- Run 52233025324 job 161524945104 completed success. Actual checkout 1b7be142dd114465baa9e29bde3decc263135907, exact pinned Dockerfile Git blob 5b1d125c106688faec861091af4b16d1de122b05.
- Workflow-only head a80c615212dba2a7d293c54402ccceeba6b5b5d8; separate proof branch, native matrix max-parallel 1.
- Artifact 18025411448, 225401 bytes, SHA256 163987e581c9628273aae715ee7d84b06ad0b1f366f3c9dceb7fd70adfe9890e independently verified. All 27 unique ZIP entries passed CRC and strict flat-path checks. Recomputed receipt from actual packaged DBs + exact Dockerfile; byte-identical to original and all six inventories independently verified by declared digest/count. Native arch checked on each image ID.
- Qualification +41 (29→70), build +3 (52→55), runtime −13 (29→16) exact installed package sets. All six package-set digests equal AMD64; targets retain distinct architecture-specific output image IDs. Same native runner's Docker cache; qualification built uncached, subsequent runtime and build stage reused; offline Docker RUNs; runtime no apk and required SSH executables present. No native product test beyond these image checks inferred.

```text
{
  "schema": 1,
  "revision": "1b7be142dd114465baa9e29bde3decc263135907",
  "arch": "arm64",
  "recipe_sha256": "2d8401502f8bc85a83aedbbb2b490c6407ed7f8f0e53afe133eab6fce5ed786f",
  "qualification_additions": [
    "agetty-2.42.3-r1",
    "blkid-2.42.3-r1",
    "cfdisk-2.42.3-r1",
    "dmesg-2.42.3-r1",
    "findmnt-2.42.3-r1",
    "flock-2.42.3-r1",
    "fstrim-2.42.3-r1",
    "hexdump-2.42.3-r1",
    "libblkid-2.42.3-r1",
    "libcap-ng-0.8.5-r2",
    "libeconf-0.8.3-r0",
    "libfdisk-2.42.3-r1",
    "libmount-2.42.3-r1",
    "libncursesw-6.6_p20260516-r0",
    "libsmartcols-2.42.3-r1",
    "libsodium-1.0.22-r0",
    "libuuid-2.42.3-r1",
    "linux-pam-1.7.1-r2",
    "logger-2.42.3-r1",
    "losetup-2.42.3-r1",
    "lsblk-2.42.3-r1",
    "lscpu-2.42.3-r1",
    "mcookie-2.42.3-r1",
    "minisign-0.12-r2",
    "mount-2.42.3-r1",
    "ncurses-terminfo-base-6.6_p20260516-r0",
    "partx-2.42.3-r1",
    "pkgconf-2.5.1-r0",
    "runuser-2.42.3-r1",
    "setarch-2.42.3-r1",
    "setpriv-2.42.3-r1",
    "sfdisk-2.42.3-r1",
    "tar-1.35-r5",
    "tzdata-2026f-r0",
    "umount-2.42.3-r1",
    "util-linux-2.42.3-r1",
    "util-linux-misc-2.42.3-r1",
    "uuidgen-2.42.3-r1",
    "wipefs-2.42.3-r1",
    "xz-5.8.5-r0",
    "xz-libs-5.8.5-r0"
  ],
  "build_additions": [
    "pkgconf-2.5.1-r0",
    "zlib-dev-1.4-r0",
    "zlib-static-1.4-r0"
  ],
  "runtime_removed": [
    "brotli-libs-1.2.1-r0",
    "c-ares-1.34.9-r0",
    "ca-certificates-bundle-20261020-r0",
    "laputa-apk-tools-3.0.8-r0",
    "laputa-libcurl-8.23.0-r0",
    "laputa-wget-1.25.0-r3",
    "libidn2-2.3.8-r0",
    "libpsl-0.21.5-r3",
    "libunistring-1.4.2-r0",
    "nghttp2-libs-1.70.0-r0",
    "pcre2-10.49-r0",
    "zlib-1.4-r0",
    "zstd-libs-1.6.0-r1"
  ],
  "inventories": {
    "alpine-base": {
      "package_count": 29,
      "sha256": "a24b05470e37c8d5f70e4bd79bca192e64e5c335d7e62d93b894ed672d7a01e0",
      "image_id": "sha256:2d75a80170d9754876d0afe00242df944d95f78d69098c39b1651fcb5aa789c4"
    },
    "toolchain-base": {
      "package_count": 52,
      "sha256": "e0de610e8feb1819ea3c50e031b2bcd6ecb911a227d2fee601bf4ce8260e981d",
      "image_id": "sha256:80d45e1dafb577675f41466c9f29fc10f022b016994e0845639950ec58fdf326"
    },
    "qualification": {
      "package_count": 70,
      "sha256": "8d6c98158c8687ce52308252748a89321adcbc3f6aa164b5895022841c294e33",
      "image_id": "sha256:b105d2ce998bdb7a3e44bafdb50fb7f29a6a1a540b38c208e64b05e0149b0983"
    },
    "build": {
      "package_count": 55,
      "sha256": "ea6a942a08880b165b5e95419a566d11429d51534efd5707e92cff5c9fba5026",
      "image_id": "sha256:cf7938c0c9fff506755ef1691f9f087bce39aa91dab5d483b09c894bdc53ce54"
    },
    "runtime": {
      "package_count": 16,
      "sha256": "a2e4e163e208ffbdbb99acea70ec3216c8cab5470fbfee43826542effb765f2a",
      "image_id": "sha256:ad8a66d4ce3bcbad84b07120c23f1914e0c3fd7034b880f4006517331f70cb23"
    },
    "runtime-reference": {
      "package_count": 16,
      "sha256": "a2e4e163e208ffbdbb99acea70ec3216c8cab5470fbfee43826542effb765f2a"
    }
  }
}
--- alpine-base.packages
acl-libs-2.3.2-r1
alpine-baselayout-3.7.2-r1
alpine-baselayout-data-3.7.2-r1
alpine-keys-2.6-r0
alpine-release-3.24.2-r0
brotli-libs-1.2.1-r0
busybox-1.37.0-r31
busybox-binsh-1.37.0-r31
c-ares-1.34.9-r0
ca-certificates-bundle-20261020-r0
coreutils-env-9.11-r0
coreutils-fmt-9.11-r0
laputa-apk-tools-3.0.8-r0
laputa-coreutils-9.11-r0
laputa-libcurl-8.23.0-r0
laputa-wget-1.25.0-r3
libattr-2.5.2-r2
libidn2-2.3.8-r0
libpsl-0.21.5-r3
libunistring-1.4.2-r0
musl-1.2.6-r2
musl-utils-1.2.6-r2
nghttp2-libs-1.70.0-r0
pcre2-10.49-r0
scanelf-1.3.9-r1
skalibs-libs-2.15.0.0-r0
utmps-libs-0.1.3.3-r0
zlib-1.4-r0
zstd-libs-1.6.0-r1
--- build.packages
acl-libs-2.3.2-r1
alpine-baselayout-3.7.2-r1
alpine-baselayout-data-3.7.2-r1
alpine-keys-2.6-r0
alpine-release-3.24.2-r0
bash-5.3.9-r1
binutils-2.45.1-r1
brotli-libs-1.2.1-r0
bubblewrap-0.12.0-r0
busybox-1.37.0-r31
busybox-binsh-1.37.0-r31
c-ares-1.34.9-r0
ca-certificates-bundle-20261020-r0
coreutils-env-9.11-r0
coreutils-fmt-9.11-r0
curl-8.23.0-r0
file-5.47-r2
git-2.54.1-r0
git-init-template-2.54.1-r0
jansson-2.15.0-r0
laputa-apk-tools-3.0.8-r0
laputa-coreutils-9.11-r0
laputa-libcurl-8.23.0-r0
laputa-wget-1.25.0-r3
libattr-2.5.2-r2
libcap2-2.78-r0
libexpat-2.11.0-r0
libgcc-15.2.0-r5
libidn2-2.3.8-r0
libmagic-5.47-r2
libncursesw-6.6_p20260516-r0
libpsl-0.21.5-r3
libstdc++-15.2.0-r5
libunistring-1.4.2-r0
make-4.4.1-r4
musl-1.2.6-r3
musl-dev-1.2.6-r3
musl-utils-1.2.6-r2
ncurses-terminfo-base-6.6_p20260516-r0
nghttp2-libs-1.70.0-r0
pax-utils-1.3.9-r1
pcre2-10.49-r0
pkgconf-2.5.1-r0
readline-8.3.3-r1
scanelf-1.3.9-r1
skalibs-libs-2.15.0.0-r0
tar-1.35-r5
tzdata-2026f-r0
utmps-libs-0.1.3.3-r0
xz-5.8.5-r0
xz-libs-5.8.5-r0
zlib-1.4-r0
zlib-dev-1.4-r0
zlib-static-1.4-r0
zstd-libs-1.6.0-r1
--- qualification.packages
acl-libs-2.3.2-r1
agetty-2.42.3-r1
alpine-baselayout-3.7.2-r1
alpine-baselayout-data-3.7.2-r1
alpine-keys-2.6-r0
alpine-release-3.24.2-r0
blkid-2.42.3-r1
brotli-libs-1.2.1-r0
busybox-1.37.0-r31
busybox-binsh-1.37.0-r31
c-ares-1.34.9-r0
ca-certificates-bundle-20261020-r0
cfdisk-2.42.3-r1
coreutils-env-9.11-r0
coreutils-fmt-9.11-r0
dmesg-2.42.3-r1
findmnt-2.42.3-r1
flock-2.42.3-r1
fstrim-2.42.3-r1
hexdump-2.42.3-r1
laputa-apk-tools-3.0.8-r0
laputa-coreutils-9.11-r0
laputa-libcurl-8.23.0-r0
laputa-wget-1.25.0-r3
libattr-2.5.2-r2
libblkid-2.42.3-r1
libcap-ng-0.8.5-r2
libeconf-0.8.3-r0
libfdisk-2.42.3-r1
libidn2-2.3.8-r0
libmount-2.42.3-r1
libncursesw-6.6_p20260516-r0
libpsl-0.21.5-r3
libsmartcols-2.42.3-r1
libsodium-1.0.22-r0
libunistring-1.4.2-r0
libuuid-2.42.3-r1
linux-pam-1.7.1-r2
logger-2.42.3-r1
losetup-2.42.3-r1
lsblk-2.42.3-r1
lscpu-2.42.3-r1
mcookie-2.42.3-r1
minisign-0.12-r2
mount-2.42.3-r1
musl-1.2.6-r2
musl-utils-1.2.6-r2
ncurses-terminfo-base-6.6_p20260516-r0
nghttp2-libs-1.70.0-r0
partx-2.42.3-r1
pcre2-10.49-r0
pkgconf-2.5.1-r0
runuser-2.42.3-r1
scanelf-1.3.9-r1
setarch-2.42.3-r1
setpriv-2.42.3-r1
sfdisk-2.42.3-r1
skalibs-libs-2.15.0.0-r0
tar-1.35-r5
tzdata-2026f-r0
umount-2.42.3-r1
util-linux-2.42.3-r1
util-linux-misc-2.42.3-r1
utmps-libs-0.1.3.3-r0
uuidgen-2.42.3-r1
wipefs-2.42.3-r1
xz-5.8.5-r0
xz-libs-5.8.5-r0
zlib-1.4-r0
zstd-libs-1.6.0-r1
--- runtime-reference.packages
acl-libs-2.3.2-r1
alpine-baselayout-3.7.2-r1
alpine-baselayout-data-3.7.2-r1
alpine-keys-2.6-r0
alpine-release-3.24.2-r0
busybox-1.37.0-r31
busybox-binsh-1.37.0-r31
coreutils-env-9.11-r0
coreutils-fmt-9.11-r0
laputa-coreutils-9.11-r0
libattr-2.5.2-r2
musl-1.2.6-r2
musl-utils-1.2.6-r2
scanelf-1.3.9-r1
skalibs-libs-2.15.0.0-r0
utmps-libs-0.1.3.3-r0
--- runtime.packages
acl-libs-2.3.2-r1
alpine-baselayout-3.7.2-r1
alpine-baselayout-data-3.7.2-r1
alpine-keys-2.6-r0
alpine-release-3.24.2-r0
busybox-1.37.0-r31
busybox-binsh-1.37.0-r31
coreutils-env-9.11-r0
coreutils-fmt-9.11-r0
laputa-coreutils-9.11-r0
libattr-2.5.2-r2
musl-1.2.6-r2
musl-utils-1.2.6-r2
scanelf-1.3.9-r1
skalibs-libs-2.15.0.0-r0
utmps-libs-0.1.3.3-r0
--- toolchain-base.packages
acl-libs-2.3.2-r1
alpine-baselayout-3.7.2-r1
alpine-baselayout-data-3.7.2-r1
alpine-keys-2.6-r0
alpine-release-3.24.2-r0
bash-5.3.9-r1
binutils-2.45.1-r1
brotli-libs-1.2.1-r0
bubblewrap-0.12.0-r0
busybox-1.37.0-r31
busybox-binsh-1.37.0-r31
c-ares-1.34.9-r0
ca-certificates-bundle-20261020-r0
coreutils-env-9.11-r0
coreutils-fmt-9.11-r0
curl-8.23.0-r0
file-5.47-r2
git-2.54.1-r0
git-init-template-2.54.1-r0
jansson-2.15.0-r0
laputa-apk-tools-3.0.8-r0
laputa-coreutils-9.11-r0
laputa-libcurl-8.23.0-r0
laputa-wget-1.25.0-r3
libattr-2.5.2-r2
libcap2-2.78-r0
libexpat-2.11.0-r0
libgcc-15.2.0-r5
libidn2-2.3.8-r0
libmagic-5.47-r2
libncursesw-6.6_p20260516-r0
libpsl-0.21.5-r3
libstdc++-15.2.0-r5
libunistring-1.4.2-r0
make-4.4.1-r4
musl-1.2.6-r3
musl-dev-1.2.6-r3
musl-utils-1.2.6-r2
ncurses-terminfo-base-6.6_p20260516-r0
nghttp2-libs-1.70.0-r0
pax-utils-1.3.9-r1
pcre2-10.49-r0
readline-8.3.3-r1
scanelf-1.3.9-r1
skalibs-libs-2.15.0.0-r0
tar-1.35-r5
tzdata-2026f-r0
utmps-libs-0.1.3.3-r0
xz-5.8.5-r0
xz-libs-5.8.5-r0
zlib-1.4-r0
zstd-libs-1.6.0-r1

```
