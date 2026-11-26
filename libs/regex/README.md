# regex

Text regular expressions for XSH's regex-lite dialect. The engine is a pinned
snapshot of `pedronaugusto/spectra` at `70a5326`; the maintained surface is
`src/root.zig`. Patterns use Rust regex syntax with leftmost-first matching,
captures, empty matches, UTF-8 byte offsets and `$1` replacement templates.

```zig
const regex = @import("regex");

var re = try regex.Regex.compile(alloc, "([A-Z]+)-(\\d+)", .{});
defer re.deinit();
var cache = try re.cache(alloc);
defer cache.deinit();
var groups: [3]?regex.Span = undefined;
if (try re.captures(&cache, "ERR-42", &groups)) {
    // groups[0] = whole match, groups[1] = "ERR", groups[2] = "42"
}
```

A compiled `Regex` is immutable; every search needs its own `Cache`. Compilation
and cache creation allocate from the caller's allocator; searches do not. There
is no scheduler, clock or I/O in this module.

## Contract

- One pattern, leftmost-first search, first match then successive matches as
  `findAll` advances past empty matches the way Rust regex does.
- `^` and `$` anchor to the whole haystack; `(?m)`, `(?i)`, `(?s)` and `(?x)`
  operate as in Rust regex. Replacement templates use `$1`, `${name}` and `$$`.
- Offsets in `Span` are byte offsets into the UTF-8 haystack; unmatched groups
  are `null`.
- Resource limits are checked before compilation: pattern 64 KiB, group nesting
  250, repetition bound 1000, NFA 10 MiB, per-search cache 32 MiB. Patterns over
  a limit fail with `error.TooLarge`; invalid syntax fails with `error.Invalid`
  or `error.Unsupported`.

## Differences from XSH regex-lite

- regex-lite has no Unicode property classes or lookaround. This module rejects
  `\p{...}`, `\P{...}` and lookaround with `error.Unsupported` instead of giving
  them Rust's meaning.
- The adapter disables Unicode for every compiled pattern, so `\d`, `\w`, `\s`,
  word boundaries and `(?i)` case folding use ASCII definitions as regex-lite
  does. Non-ASCII text remains valid UTF-8 and still matches as literal text;
  callers do not need to restrict patterns. The pinned cases
  `tests/xsh-contract/regex/ascii-classes` and `ascii-boundaries` record the
  non-ASCII digit, letter, whitespace, mixed-boundary and case-fold observations
  from XSH `88c37ad`.
- The engine bounds automaton size and repetition but, unlike regex-lite, also
  bounds cache and nesting explicitly. Patterns that regex-lite accepts near
  those bounds can be rejected here.
- POSIX leftmost-longest matching is a separate library and is not provided.

The contract cases under `tests/xsh-contract/regex/` are recorded from XSH at
baseline `88c37ad` and replayed by `./zig build test-unit -Dmodule=regex`.
