# zzdoc

`tools/zzdoc` renders [scdoc](https://git.sr.ht/~sircmpwn/scdoc) source into
roff manpages, so a build needs no installed `scdoc`. It is maintained from
`rockorager/zzdoc` at `7bf0486`, a port of scdoc that also ports scdoc's tests.

## In a build

Add `zzdoc` to `build.zig.zon` as a local path dependency, then:

```zig
const zzdoc = @import("zzdoc");

pub fn build(b: *std.Build) void {
    // docs/foo.1.scd becomes <prefix>/share/man/man1/foo.1
    zzdoc.installManpages(b, .{ .root_doc_dir = b.path("docs") });
}
```

`zzdoc.addManpages(b, b.path("docs"))` returns the `man<section>/` tree as a
`LazyPath` without installing it. Pages are rendered again on every build.

## As a command or a module

`zzdoc` reads scdoc source on stdin and writes roff to stdout.
`zzdoc <input-dir> <output-dir>` renders every `*.scd` file in a directory. It
deletes `<output-dir>` first, so pages whose source is gone don't stay, and
refuses one that holds the sources.

`zzdoc.generate(io, allocator, environ, writer, reader)` renders one page.

`SOURCE_DATE_EPOCH` sets the page's date, for reproducible builds. A value
outside the years 0000 to 9999 is an error. Dates come from the `zeit` module
of `libs/datetime`.

## Differences from the donor

- A table may have several rows and several columns. The donor refused every
  such table with `ExpectedEqualColumns`.
- A cell with a blank alignment takes the alignment above it. The donor made it
  left-aligned.
- Text that follows a table no longer ends up inside the table's cells, a cell
  continued on the next line keeps its first line, and the last row must have
  every column.
- A source line never becomes a roff request: a leading period or apostrophe is
  escaped after a `++` break and after a backslash too. The donor also dropped a
  leading period and the character after it.
- `+` and a closing `_` at the very end of the source keep their meaning.
- A second section in the preamble is an error.
- A source with no preamble, or one whose read fails, is an error. The donor
  wrote a page cut short and reported success.
- A negative `SOURCE_DATE_EPOCH` rounds down to its own day.

The donor's tests are its port of scdoc's. The output hasn't been compared with
a running `scdoc`.

`./zig build test-unit -Dmodule=zzdoc` runs the tests.
