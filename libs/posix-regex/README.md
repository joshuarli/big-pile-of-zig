# posix-regex

Byte-oriented POSIX BRE and ERE matching with leftmost-longest semantics. The
engine is the musl-derived C source XSH compiles at `88c37ad`, vendored
unmodified under `vendor/musl-regex` and compiled by this package's Zig build
without a libc link. Zig supplies the few C entry points the engine uses
(`malloc`, `realloc`, `calloc`, `free`, `strcmp`, `snprintf`, `qsort`, ctype
helpers) and the C-locale wide-character adapters from the donor's `locale.c`.
C allocations go through Zig's page allocator behind the exported `malloc`
family; there is no hidden per-call allocator in the public API. Supported
targets are macOS arm64 and Linux arm64 and x86_64; the C ABI layout on other
targets is unverified.

```zig
const posix = @import("posix-regex");

var re = try posix.Regex.compile(alloc, "(a|ab)", .{ .extended = true });
defer re.deinit();
const captures = (try re.captures(alloc, "ab", 0)).?;
// captures.slots[0] and slots[1] are both 0..2: leftmost-longest wins.
```

`compile` takes `Flags{ .extended, .ignore_case, .host_dialect }`. `captures` takes a byte
subject and a byte offset, returns ten capture slots as XSH does, and applies
`REG_NOTBOL` for nonzero offsets. `capturesAt` accepts a signed offset so a
negative value is rejected like XSH's `usize` conversion. `find` returns
nonoverlapping spans, advancing one byte after an empty match. All matches use
the C locale: `[[:alpha:]]` rejects non-ASCII bytes, and pattern and subject
bytes above 127 are never decoded as UTF-8.

Failure paths are errors, not sentinel values: a NUL in a pattern or subject,
an out-of-range offset, a malformed pattern and unsupported GNU word-boundary
escapes (`\b`, `\B`, `\<`, `\>`) are all rejected unless `host_dialect` is set.
`Regex.errorMessage` renders the engine's `regerror` text for a code, and
`refusal` returns XSH's message for a pattern `compile` refuses: the
`regerror` text, or XSH's wording for a NUL or a word-boundary escape.

## Known differences from XSH

- XSH returns a `Result` and reports regex errors with two error kinds; this
  package uses typed Zig error sets.
- XSH's host dialect (`captures_host_bytes`) is `host_dialect`: the same musl
  engine without the word-boundary refusal, which is what XSH runs at the
  compatibility target on every platform it links its bundled engine on. XSH
  built against musl libc calls the libc `regcomp` instead, which is the same
  source.
- The text `rx"..."`, `Regex.find`, `Regex.replace` engine is regex-lite and is
  out of scope here. The divergence case under
  `tests/xsh-contract/posix-regex/leftmost-longest-divergence` records XSH's
  leftmost-first text captures beside this engine's leftmost-longest ones.
- The C snapshot is compiled from `vendor/musl-regex`. Consuming the package
  outside this checkout requires that directory; `scripts/export.py` does not
  yet copy it into an exported package.
