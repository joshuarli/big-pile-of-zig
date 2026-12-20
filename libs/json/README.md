# `json`

Strict JSON for XSH, built on `std.json`'s scanner. The reader emits events
into a caller-supplied `Sink`; it never builds a generic value tree. Duplicate
object names, numeric ranges and resource budgets are enforced by the reader,
not by a consumer.

## Reading

```zig
const json = @import("json");

var diagnostics: json.Diagnostics = .{};
var events = try json.parseToEvents(gpa, source, .{}, &diagnostics);
defer events.deinit();
```

`parse` sends `Event` values in document order to any `Sink`. A sink decides
what to keep: a typed struct, projected fields, or nothing. Strings in an event
are borrowed and valid only for the duration of the callback; `EventList`
copies them when the caller wants to retain the sequence.

Every failure is an error union plus `Diagnostics`: `kind`, line, column, byte
offset and, for JSON Lines, the 1-based item index. Diagnostics own their
message storage, so the slice survives the parse.

## Numeric policy

- A literal with no fraction or exponent must fit `i64`. Anything larger,
  including `18446744073709551616`, is `error.Overflow`.
- A literal with a fraction or exponent is parsed as `f64`. It becomes an
  integer only when it is finite, integral, and exactly representable as
  `i64`. Thus `-0.0` becomes `0`, `1e2` becomes `100`, and
  `1.0000000000000000000001` becomes `1`; `0.1` stays a float.
  ZXSH enables `Options.preserve_floats` to retain the float type and the
  sign of negative zero for literals with a fraction or exponent.
- A non-finite result such as `1e999` is `error.Overflow`.

## Budgets

`Options` defaults match XSH at contract baseline `88c37ad`: 128 nesting
levels, 16 MiB per string or number, 1,000,000 values, 4,000,000 events, and
64 MiB of input. `error.Limit` reports a budget failure.

## JSON Lines

`Lines` reads one newline-delimited document at a time. Blank lines are
skipped but counted. Each `next()` returns one owned `Record`; deinitialize it
before asking for the next one. A malformed later record returns an error while
earlier records have already been delivered, and `diagnostics` reports its
physical line and item index. `readSource` fills a bounded buffer from a
`std.Io.Reader`: it reads one byte past `input_limit` to prove the source ended,
so an oversized source is `error.Limit` rather than a valid prefix. A reader
failure stays `error.Io` and an allocation failure stays `error.OutOfMemory`.

## Differences from XSH

- XSH values, path helpers (`json.get`/`set`/`remove`), `require` and schema
  checks belong to the interpreter and are not part of this library.
- XSH sorts object names when it encodes records. Events preserve source
  order; callers that need sorted output must sort names before encoding.
- XSH's `CodecError.UnsupportedValue` covers values this reader never sees,
  because it has no notion of interpreter-only values such as paths.
- `json.lines` in XSH produces a list; `Lines` here is an incremental reader.

## Verification

`./zig build test-unit -Dmodule=json` runs the unit tests, the ported XSH
contract cases under `tests/xsh-contract/json`, and a curated subset of
JSONTestSuite cases. The XSH observations are recorded with
`scripts/xsh-oracle.sh`.
