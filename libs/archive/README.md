# archive

TAR and ZIP readers, plus a TAR writer, for the BPOZ-54 campaign. The code is
ported from `pedronaugusto/hold@a54a7a0fc1b2174f08bfd4a5f7d552544feb623a`
(MIT; `LICENSE`), without hold's extractor, 7z reader, ZIP writer, ZIP stream
reader or encrypted-entry support.

## Contract

`archive.tar.Reader` reads forward from any `std.Io.Reader`: v7, ustar, GNU
(long names, long links, base-256 numbers), PAX local and global headers and
raw-byte paths. It checks each header checksum, refuses a declared length past
`Limits`, and requires two zero blocks at the end; a missing or dirty trailer
is an error. Entry contents are read through `contents()`; `next()` skips
whatever the caller left unread. GNU and PAX sparse members are reported as
`Kind.other` rather than materialized.

`archive.tar.Writer` writes ustar, PAX or GNU archives to a `std.Io.Writer`.
An entry is `begin()` or `add()` followed by exactly its declared contents;
`finish()` writes the trailer and pads to the blocking factor. With
`blank_devices`, a GNU header that is not a device's leaves devmajor and
devminor NUL; with `.checksum = .nul` and `.blocking_factor = 1` it writes
the bytes of the Rust `tar` crate's GNU headers, as XSH's `archive.create`
does.

`archive.zip.Archive` opens seekable input (`memory` or a file reader) through
its central directory, including ZIP64, checks bounds and refuses overlapping
entries. STORE and DEFLATE contents are read one entry at a time through
`contents()`; the declared size and CRC-32 are checked at the end. Other
methods and all encrypted entries are refused. A symlink's target is its
contents, as in XSH.

## Parity with the XSH baseline

`test/oracle/` holds canonical listings captured from the pinned baseline
`laputa-systems/xsh@88c37ad65c5261e6b0ca11ace62347496119a425`. Each line is

```
kind|lowercase-hex-name|size|mode|seconds|uid|gid|lowercase-hex-link|link-count
```

with `-` for absent fields, followed by `finish|structure-complete|outer-complete`.
`test/listing.zig` emits the same lines from this library and `test/oracle.zig`
compares them for all 23 imported TAR and ZIP fixtures. All 23 match.

The baseline was used directly, without editing it. The comparison was made
with a Rust binary whose manifest is `test/oracle/Cargo.toml` and whose source
is `test/oracle/src/list.rs`, built offline against the baseline crate in
scratch and run as:

```
cp ~/repos/laputa-systems/xsh/.cargo/config.toml .work/tmp/oracle/.cargo/config.toml
cp libs/archive/test/oracle/Cargo.toml libs/archive/test/oracle/src .work/tmp/oracle/
cd .work/tmp/oracle && cargo build --offline
./target/debug/archive-oracle tar ../../imports/hold/testdata/tar/gtar-pax.tar
./target/debug/archive-oracle zip ../../imports/hold/testdata/zip/infozip-deflate.zip
```

The Zig side was the same canonical writer used by `test/oracle.zig`, driven by
a scratch executable built with the pinned compiler. Expected files were
written from the Rust output and are compared byte for byte by the registered
test. `scripts/xsh-oracle.sh` from BPOZ-28 is not present in this checkout, so
no BPOZ-28 oracle result is claimed here.

## Known differences from XSH

- ZIP creation, extraction, outer compression sniffing, 7z, encryption and
  streamed ZIP input are outside this library. XSH owns those policies above
  the reader; `zip.Source` has only seekable variants.
- TAR `mode` keeps the whole header field, so a GNU oldgnu header's file-type
  bits are visible. XSH does the same; hold masked them to `0o7777`.
- Sparse members are listed as `Other`; their holes are not expanded.
- XSH reports no ZIP owner ids or a ZIP mtime unless a UTC timestamp extra
  field supplies one. This reader follows that rule; hold's libarchive
  manifests may show a local-time mtime or an owner where XSH shows none.
  The imported manifests are compared only where libarchive and XSH agree;
  the oracle fixtures cover every imported archive.
- macOS libarchive wrote NFD names into some manifests while XSH lists their
  raw PAX bytes; the manifest test composes `e` + combining acute to `é` for
  comparison. The oracle comparison does not normalize.
- No cancellation or fault-injection seam is exposed by the low-level readers;
  callers own budgets and cancellation around the `std.Io` streams.

## Tests

`./zig build test-unit -Dmodule=archive` runs four test binaries: the source
tests, the ported hold cases and fixture manifests, the XSH listing cases, and
the baseline oracle comparison.
