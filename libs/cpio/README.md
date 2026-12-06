# cpio

Readers and writers for the newc family of CPIO archives. The code is seeded
from `pedronaugusto/preflight@a496f993e8f6aa74b1818a025b93635624446799`
(MIT; `LICENSE`), whose unmodified snapshot is in `donor/`. The snapshot's
whole-buffer, newc-only reader became a streaming reader with header checks
and CRC-newc payload validation.

## Contract

`cpio.Reader.init(gpa, input, scratch, options)` reads forward from any
`std.Io.Reader`. `next()` returns one `Entry` at a time and `null` at the
`TRAILER!!!` member; the entry's `name` and `link` borrow from the reader until
the next call. `contents()` returns a `std.Io.Reader` over exactly `Entry.size`
payload bytes. Metadata carries the mode, inode, uid, gid, nlink, mtime,
device numbers, kind and raw-byte name from the header.

Both `070701` (newc) and `070702` (CRC-newc) are accepted. Each of the thirteen
header fields must be eight hex digits; a name must be nonempty, NUL-terminated
and contain no other NUL; name, payload, padding and member counts are bounded
by `Options`. A missing field, a bad magic, a length past the input or a dirty
trailer is an error (`ReadError`), never a panic. Input errors are reported as
`error.ReadFailed`.

For CRC-newc, the header's check field is the payload's 32-bit wrapping byte
sum. It is checked for file payloads as they are read, and for symlink targets
and skipped files before the next member is returned. A disagreement is
`error.ChecksumMismatch` (from `next()` when skipping) or `error.ReadFailed`
with `Reader.err() == error.ChecksumMismatch` from `contents()`. A CRC archive
whose entries were never read cannot be finished successfully.

`cpio.Writer` writes newc members to a `std.Io.Writer`; `add()` writes one
entry, `begin()` and `end()` frame a payload the caller streams to `out`, and
`finish()` writes the trailer with mode 0, as GNU cpio and XSH do. `Entry.rdev`
is a device's own numbers (rdevmajor, rdevminor); `Entry.device` is the
devmajor and devminor fields. A writer never buffers the archive.

## Parity with XSH

The cases in `tests/xsh-contract/cpio/` were recorded with
`scripts/xsh-oracle.sh` against `laputa-systems/xsh@88c37ad` and are replayed
by `./zig build test-unit -Dmodule=cpio`. Their origins name the XSH source:
the `archive` stdlib test for listing, creation and round trips, and
`crates/xsh-archive/src/cpio_reader.rs` for CRC and header rejection.

Known differences:

- XSH's archive engine also reads odc and bin CPIO; this library reads only
  newc and CRC-newc, as BPOZ-55 requires.
- XSH applies its global archive `Budget` to entries and output; this library
  applies the explicit `Options` limits instead.
- XSH's lazy `archive.list` does not read file bodies, so a bad CRC payload
  can go unnoticed until extraction. This library verifies a CRC payload even
  when the caller skips an entry.
- This library is a codec: it does not extract members into a filesystem or
  apply XSH's collision, ownership or link policy. That belongs to verified
  extraction (BPOZ-56).
- XSH's writer emits newc through `archive.create`; this writer emits newc
  only and does not offer CRC-newc creation.
