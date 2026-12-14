# datetime

Calendar, time-zone, locale and long-double formatting adapters for XSH. The
pinned `rockorager/zeit@da33636` snapshot supplies the pure-Zig calendar
reference; host adapters own the behavior XSH gets from the platform C library.

The library has no runtime and no global state except the process `TZ` variable
that the host calendar adapter reads. The caller owns the allocator and all
returned slices. Time-zone metadata is read from the host's zoneinfo through
`localtime_r`, as in XSH.

## API

```zig
const datetime = @import("datetime");

const fields = try datetime.time.toCalendar(-1, true);
const epoch = try datetime.time.fromCalendar(2000, 2, 29, 12, 34, 56, true, false);
const text = try datetime.time.format(alloc, epoch, "%F %T %z", true);

var numeric = try datetime.locale.numericInfo(alloc, "C");
defer numeric.deinit(alloc);
var info = try datetime.locale.timeInfo(alloc, "C");
defer info.deinit(alloc);

var parsed = try datetime.numeric.parse(alloc, " \t-0x1.8p+2tail");
defer parsed.deinit(alloc);
var formatted = try datetime.numeric.format(alloc, "1.25tail", 'f', 2, false);
defer formatted.deinit(alloc);
```

- `time.toCalendar` / `time.fromCalendar` mirror XSH's `Calendar` fields and
  strict round-trip validation. `normalize = true` delegates DST gap resolution
  to host `mktime`, as in XSH.
- `time.format` implements XSH's `strftime` extension: `%N` widths, `%s`, `%q`,
  `%z` with one to three colons, flags `_ - 0 ^ # +`, widths, `%P`, `%k`, `%l`,
  and a 65 536-byte total bound. Other directives go to host `strftime`.
- `time.formatEpochMsUtc` and `time.utcCalendar` use the `zeit` snapshot for
  civil dates. `time.durationCompact` reproduces XSH's fixed-width durations.
- `time.setTimeZone` sets the process `TZ` and calls `tzset`; it is the explicit
  host adapter used by the recorded DST cases.
- `locale.numericInfo` and `locale.timeInfo` open a locale object with
  `newlocale`, copy `nl_langinfo_l` bytes into caller-owned memory and close the
  object. On musl, they copy the pinned XSH projection of GNU libc metadata
  instead. The process and thread locale are never changed.
- `numeric.parse` and `numeric.format` call a small C adapter so the host's
  `long double` ABI stays inside C. They return consumed byte counts, an ERANGE
  flag, a total-order key, or formatted text.

Allocation failures and host failures are errors. Invalid names produce
`error.InvalidName`, missing locales `error.Unavailable`, impossible civil dates
`error.InvalidCalendarDate`, timestamps outside host `time_t` or nanosecond range
`error.TimestampOutOfRange`, and format violations `error.FormatTooLarge`,
`error.FormatWidthTooLarge`, `error.FormatContainsNul` or
`error.FormatNotRepresentable`. XSH uses different error-kind strings for the
same conditions; the observable accept/reject behavior is the same.

## Known differences from XSH and platform behavior

- XSH uses Rust error kinds (`locale-name`, `locale-unavailable`,
  `numeric-long-double`, `timestamp out of range`). This library names the same
  conditions with the Zig errors above.
- XSH's musl build embeds a GNU libc locale projection and rejects unknown
  locale names. This adapter always asks the host C library. On glibc Linux and
  macOS the C/POSIX observations are identical; on Alpine/musl French locales
  are not available and `numericInfo` returns `error.Unavailable`.
- glibc Linux exposes `fr_FR.ISO-8859-1` with an NBSP thousands separator and
  Latin-1 month names; macOS exposes `fr_FR.UTF-8` but not that alias. Both
  hosts agree on `fr_FR.UTF-8` (comma decimal, U+202F separator, `févr.`).
  `tests/platform_tests.zig` asserts these per-host facts.
- C `long double` differs by target: 53 significand bits on macOS arm64, 64 on
  x86_64 macOS and Linux, 113 on Linux aarch64. `numeric.precision()` reports
  the host value, and `tests/platform_tests.zig` asserts the target-specific
  precision and the XSH precision-conditional parse/format behavior. The
  recorded oracle case deliberately avoids precision-dependent output so one
  `expected.zon` replays on every host.
- A DST gap with `normalize = true` can resolve to either side of the gap when
  host `mktime` chooses it. The recorded case accepts both host choices after
  normalizing them to one token.
- XSH's `time.now`, `monotonic`, `boottime`, `measure` and `sleep` are clocks
  and effects outside this library; only the calendar, zone, locale and
  numeric adapters named by BPOZ-47 are in scope.
- The `zeit` snapshot is unmodified except for one `ziglint-ignore: Z022`
  comment on its own test binding, added so the root lint gate can scan the
  imported source.

## Security

Format strings, locale names and numeric inputs are untrusted script data.
Format strings are bounded to 65 536 bytes and rejected when they contain NUL;
widths are bounded before they can grow an allocation. Numeric input is copied
once into a NUL-terminated buffer and passed to the C adapter as data. Locale
names are copied into a NUL-terminated buffer and never interpolated into shell
or format strings. `TZ` is set only through the explicit adapter.

## Verification

`./zig build test-unit -Dmodule=datetime` runs the zeit donor tests (33), the
ported `time_calendar_tests.rs` cases (7), the platform assertions (3) and the
five recorded XSH cases (5). The cases live in `tests/xsh-contract/datetime`
and were recorded with `scripts/xsh-oracle.sh record` at XSH `88c37ad`;
`scripts/xsh-oracle.sh check` replays them byte for byte. Their origins are
named in each `case.zon`. All five cases were checked on macOS arm64 and on
Linux aarch64 (Alpine, musl) at the pinned baseline; their stdout is identical
on both hosts. The Linux verification container installs `tzdata` and links
`/etc/localtime` so the zeit donor's zoneinfo tests can run, and uses a Rust
toolchain new enough to build the XSH oracle baseline.
