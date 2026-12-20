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
- `^` and `$` anchor to the whole haystack. Inline flags select multiline,
  case-insensitive, dot-all, and extended modes. Replacement templates use
  `$1`, `${name}` and `$$`.
- Dot, literals, bracket ranges and negated bracket classes match Unicode
  scalars. Shorthands such as `\d`, `\w` and `\s`, word boundaries and
  case folding use ASCII definitions. The `u` flag is accepted and has no effect.
- Offsets in `Span` are byte offsets into the UTF-8 haystack; unmatched groups
  are `null`.
- Bracket classes support literal scalars, ranges and POSIX classes. Nested
  bracket classes and class set operators are rejected.
- Resource limits are checked before compilation: pattern 64 KiB, group nesting
  250, repetition bound 100000, NFA 10 MiB, per-search cache 32 MiB. Patterns over
  a limit fail with `error.TooLarge`; invalid syntax fails with `error.Invalid`
  or `error.Unsupported`.
- `refusal(gpa, pattern)` returns regex-lite's message for a pattern it
  refuses, such as `found open group without closing ')'`, or null when the
  pattern compiles or the refusal is one of this module's resource limits.

## Optional lookaround

Set `.lookaround = true` in `Options` to enable `(?=...)`, `(?!...)`,
`(?<=...)` and `(?<!...)` in the Rust parser. Lookbehind requires a fixed
number of Unicode scalars. For example, `(?<=é|a)x` is valid and
`(?<=é|ab)x` is invalid. Captures outside assertions retain their numbering.
Captures inside assertions remain unsupported.

Set `.finite_backreference = true` to enable one numbered backreference
in a top-level sequence. The captured group must contain one literal or
a positive class of up to 16 literal scalars, optionally followed by a
greedy `?` inside the group. The reference may itself be captured.
For example, `^(['"]?)([0-9]+)(\1)$` accepts matching quotes or no quotes.
The parser expands the choices into ordered alternatives with the same
capture numbers. A single search stays linear in the input length. Repeated
searches can rescan suffixes. With a backreference, quantifiers allowing
multiple iterations require a single consuming atom. Repeated groups can
change capture results or bypass the reference engine's backtracking limit.
Named references, top-level flag changes and unbounded captures remain unsupported. Expansion
requires case-sensitive matching and the default greedy repetition order.

Use `refusalWithOptions(gpa, pattern, options)` for the same dialect as
compilation. A valid construct the engine cannot execute has no syntax
diagnostic. The search oracle stores one bit per stored assertion row per
input position within `limits.oracle` (2 MiB by default). Searches exceeding
that budget return `error.HaystackTooLong`.

## Differences from XSH regex-lite

- By default the module follows regex-lite and rejects
  `\p{...}`, `\P{...}` and lookaround with `error.Unsupported` instead of giving
  them Rust's meaning.
- The engine bounds automaton size and repetition but, unlike regex-lite, also
  bounds cache and nesting explicitly. Patterns that regex-lite accepts near
  those bounds can be rejected here.
- POSIX leftmost-longest matching is a separate library and is not provided.

The contract cases under `tests/xsh-contract/regex/` are recorded from XSH at
baseline `88c37ad` and replayed by `./zig build test-unit -Dmodule=regex`.
