# Changelog

All notable changes to toml are recorded here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

### Added

- Use `encodeWithSource` to update a document without rewriting retained TOML syntax and comments.

- `ParseOptions.preserve_numeric_utc` retains numeric UTC offsets for `Datetime.writeCalendar`.

- `parseToEvents`, `Event`, `Sink`, `EventList`, `EventOptions` and
  `checkXshPolicy` give TOML the event interface `libs/json` has, including the
  `datetime` arm and XSH's calendar and non-finite-float policy.
- `Diagnostics.kind` classifies duplicate keys, overflow and limit failures for
  callers that map a parse error to a stable variant.

### Changed

- The parser depends on `stdx`. `stdx.utf8.validUpTo` finds the first byte
  that breaks the source in one pass, so a source that is not valid UTF-8 is
  no longer walked twice, and a consumer fetches `stdx` with the package.

## [0.3.0] - 2026-11-16

### Changed

- `toml` builds with Zig 0.17 only. `minimum_zig_version` is `0.17.0`, and Zig
  0.16 is no longer supported.

## [0.2.1] - 2026-11-02

### Changed

- `toml` builds with Zig 0.16 and 0.17. `minimum_zig_version` stays `0.16.0`,
  and CI tests both versions.

## [0.2.0] - 2026-10-31

### Changed

- `Document`, `Diagnostics`, `Table`, `Array`, and `Datetime` require every
  field, so a bare `.{}` or a partial literal no longer compiles. Build a tree
  by hand with `Diagnostics.empty`, `Table.empty`, `Array.init(kind)`, and
  `Datetime.init(kind)`.

## [0.1.0] - 2026-10-29

### Added

- `parseFromSlice` and `parseFromSliceLeaky` read a TOML 1.1.0 document into a
  `Document`, a `Value` tree in one arena. A syntax error is
  `error.SyntaxError`, and `ParseOptions.diagnostics` points at a caller-owned
  `Diagnostics` with a byte span, a one-based line and column, and a message.
- `Document.deinit` frees the parse.
- `Value`, `Table`, `Array`, and `Datetime` describe the tree, with tables in
  document order and all four datetime forms.
- `stringify` writes a tree as TOML 1.0.0 that parses back to an equal tree,
  quoting keys only when the bare form cannot carry them. Any 1.0 parser reads
  its output.
- The toml-test corpus runs in `just test`: 218 valid documents parse and match
  their JSON expectations, 502 invalid documents are rejected, and every valid
  document round-trips through the writer.
- `just fuzz` runs the parser over arbitrary bytes and checks the
  write-and-reparse property.
