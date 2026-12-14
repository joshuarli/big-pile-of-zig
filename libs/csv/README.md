# csv

Streaming CSV and TSV records for XSH, ported from
`matthewtolman/zig_csv@06b1864` (MIT; see `LICENSE`) to Zig 0.17.1.

## Contract

- `zero_allocs.slice` parses an in-memory document without allocations; fields
  stay quoted and are decoded on demand.
- `zero_allocs.stream` parses from a `std.Io.Reader` in 64-byte chunks and
  writes decoded fields to a `std.Io.Writer`. A quoted final field at EOF is
  completed, and fields crossing a chunk boundary are preserved.
- `allocs.column`, `allocs.map` and `allocs.map_temporary` allocate rows from a
  caller-supplied allocator. Rows own their memory and are released with
  `Row.deinit()`.
- `writer` writes rows of Zig tuples or slices of byte strings with configurable
  delimiter, quote and line ending.
- `xsh` is the XSH-facing facade. `xsh.decode` validates the delimiter, rejects
  non-UTF-8 input, enforces consistent record widths, rejects duplicate header
  names and returns a complete document. `xsh.Rows` reads one CSV or TSV row
  at a time from a UTF-8 slice. Its fields can borrow both the input and the
  caller's scratch arena. `xsh.encode` orders named fields by explicit columns
  (or infers them from the first row) and supports opt-in formula escaping.

`xsh.Error` uses XSH's variants: `Options` for invalid delimiters and duplicate
column lists, `Encoding` for invalid UTF-8, `DuplicateKey` for duplicate
headers, `Syntax` for malformed records, `UnsupportedValue` for record shapes
the table codec cannot represent, and `Limit` for oversized input.

## Differences from XSH

- XSH decodes records into value maps or arrays; this library exposes positional
  `Record.fields`. Callers that need named fields must keep the returned
  `Document.columns` alongside each record.
- XSH decodes into value maps; `xsh.decode` returns positional records plus a
  separate `Document.columns` slice. `xsh.encode` takes named rows and infers
  columns from the first row when none are passed.
- XSH's `csv.read`/`csv.write` path APIs and their `input_path` error field live
  in the interpreter; this library operates on readers, slices and writers only.
- XSH's TSV preset recognizes `\t`, `\n`, `\r`, `\\` and `\N` in fields. The
  encoder writes tabs and backslashes with those escapes; other XSH value types
  are outside this library's scope.
- The donor's own limit-based errors map to `Limit`, and its quote and line
  ending errors map to `Syntax`.
