# cpio

Newc CPIO reader and writer seeded from
`pedronaugusto/preflight@a496f993e8f6aa74b1818a025b93635624446799`
(MIT; `LICENSE`). The unmodified snapshot lives in `donor/`.

## Contract

`cpio.Writer` writes newc (`070701`) members to a `std.Io.Writer`. An entry is
a name, a kind (directory, file or symlink), permission bits and its payload;
`finish` writes the `TRAILER!!!` member.

`cpio.Reader` reads members from a whole buffer, one `next` at a time, and
returns `null` at the trailer. A short header, a length past the end of the
buffer, a bad magic or an unknown kind is an error, never a panic.

The ported reader is whole-buffer and newc-only. XSH reads CRC-newc as well,
and checks the filename's NUL termination and the header's numeric fields;
those checks are added in a later commit.
