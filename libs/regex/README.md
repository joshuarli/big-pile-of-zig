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
  case folding use ASCII definitions by default.
- Offsets in `Span` are byte offsets into the UTF-8 haystack; unmatched groups
  are `null`.
- Bracket classes support literal scalars, ranges and POSIX classes. Nested
  bracket classes and class set operators are rejected.
- Resource limits are checked before compilation: pattern 64 KiB, group nesting
  250, repetition bound 100000, NFA 10 MiB, per-search cache 32 MiB. Patterns over
  a limit fail with `error.TooLarge`; invalid syntax fails with `error.Invalid`
  or `error.Unsupported`.
- `Regex.check(gpa, pattern, options)` accepts and refuses exactly what
  `Regex.compile` does, with the same errors, without building the search
  engines.
- `refusal(gpa, pattern)` returns regex-lite's message for a pattern it
  refuses, such as `found open group without closing ')'`, or null when the
  pattern compiles or the refusal is one of this module's resource limits.

## Optional Python classes

ZXSH sets `.python_classes = true` so an explicit `(?u)` selects Unicode
shorthands and word boundaries. `(?-u)` restores ASCII. Folding stays ASCII
in both modes. Other callers retain the default behavior where `u` has no
effect.

Word characters comprise Unicode 16 letters and numbers plus underscore.
Digits use decimal numbers only. Space matches Unicode whitespace and
U+001C through U+001F. The digit and word ranges in `donor/src/python_classes.zig`
use the pinned XSH `unicode-general-category` 1.1.0 table. To regenerate them,
coalesce adjacent General_Category intervals in Nd for digits and L or N
plus U+005F for words. The [Unicode license](deps/xenoglyph/src/UNICODE-LICENSE.txt)
covers the data. The same sorted ranges serve bounded class compilation and
word boundary checks.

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

## Look-around and backreferences without limits on form

`regex.Backtrack` runs what the linear engine cannot: any numbered or named
backreference, and groups inside an assertion. It is a port of XSH's
regex-lite with its parser, preference order and messages. `suspects`
tells which patterns may need it, `compile` returns null for one with neither
construct. `unspaced` rewrites `a{1, 2}` as `a{1,2}`, a form that regex-lite
reads and the linear engine does not.

A search can take exponential time. As in regex-lite it may take 1,000,000
steps plus 200 per byte of text, then returns `error.BacktrackLimit`. A
replacement or a walk over matches gets that much for each search.

```zig
var message: []const u8 = "";
var program = (try regex.Backtrack.compile(gpa, "(a+)-\\1", &message)).?;
defer program.deinit();
var cache: regex.Backtrack.Cache = try .init(gpa, &program);
defer cache.deinit();
if (try program.search(&cache, "aa-aa", 0)) {
    // cache.group(1).? is the first group
}
```

`Backtrack.refusal(gpa, pattern)` gives regex-lite's message for any pattern
it refuses. ZXSH uses it to decide which patterns are valid.

## Differences from XSH regex-lite

- By default the module follows regex-lite and rejects
  `\p{...}`, `\P{...}` and lookaround with `error.Unsupported` instead of giving
  them Rust's meaning.
- The engine bounds automaton size and repetition but, unlike regex-lite, also
  bounds cache and nesting explicitly. Patterns that regex-lite accepts near
  those bounds can be rejected here.
- A count after `(?U)` is refused, as in `a(?U)*`; regex-lite repeats the `a`.
- When a repeated group can match nothing, as in `(a|b*)*`, the group may end
  on another turn than in regex-lite. The whole match is the same. regex-lite's
  own two engines differ in this too.
- POSIX leftmost-longest matching is a separate library and is not provided.

`./zig build fuzz -Dmodule=regex` compares the engine with `Backtrack` and runs
the donor's properties.

The contract cases under `tests/xsh-contract/regex/` are recorded from XSH at
baseline `88c37ad` and replayed by `./zig build test-unit -Dmodule=regex`.
