# BPOZ-106 read-only discovery focused qualification

Actual isolated qualification of the exact source commit
24b1120866823fe1618a079c147c2b43593567a7. All 25 compiled package/test files
match the Git object IDs in `source-basis.txt` (143,089 total source bytes).
No package dependency stubs or alternative compiler were used.

## Actual result

- Verified pinned Zig 0.17.1 Linux x86-64 payload tree digest
  aa10ce205950818f20af75b6a34c9b1adeca1e0badb976377a2e37fe0bdde051.
- fmt check on the three touched Zig sources: exit 0, empty output.
- Exact package test source, focused on "block discovery": exit 0, two of
  two selected tests passed. See `package-test.txt` (SHA-256
  bacf85982821d13aaef136f854a61268a88fb77e61ee9a842cadd5a39ed83a7c).
- Separate 70-device independent fixture: exit 0, one test passed with
  all counter/partition rows exact. See `independent-test.txt`
  (SHA-256 fd4f89ad3f9d1aea364f894bdec32a3466f64c34c4996136b594da02ae315337)
  and the exact scratch-only fixture source with SHA-256
  da78a28b7877ebdd84c0a46aef61a5301e1ecb3b183e917159050b4881d4934e.

These are native Linux x86-64 tests using the specified musl target.
They are not a full system-package gate, actual live-device scan,
ZXSH command integration, Linux arm64 or macOS qualification, or a
partition/supervisor implementation. No real device file was opened
or written; all fixture files and symlinks were created under Zig's
discardable test temp directories. No production code changed during
qualification.

## Independent source-derived matrix

The pinned Rust reference helper `block_device_record`
(XSH 88c37ad65c5261e6b0ca11ace62347496119a425,
`src/modules/linux/block.rs`) was inspected. The independent matrix
was generated with hosted arbitrary-precision arithmetic from its
signed integer parsing, default values, existing saturation formula,
and direct-child marker rule, rather than deriving expected values
from the Zig implementation. It creates all 70 device-name fixtures
in reverse order, checks the sorted output and every reported field,
uses malformed and missing values, signed limits, invalid UTF-8 and
different logical-sector sizes, and requires the lexically sorted
partition names. The model is a source-derived independent comparator,
not an execution of Rust's hard-coded /sys/block stream.

## Source review

The routine opens only the explicitly supplied block-root directory and
relative fixed attribute names. Device path strings under /dev are derived
metadata and are not opened. It follows normal sysfs class symlinks,
including during fixture replay; the supplied root must therefore be a
trusted sysfs/fixture tree, not a security boundary for hostile symlinks.
Missing top-level roots report UnexpectedIo. Missing/dangling per-device
roots use the same default row as the pinned reference. A marker must
exist at an immediate child path; partition file contents do not
determine membership. All allocations returned in the snapshot have an
explicit release operation. The test allocator checked normal fixture
cleanup. Actual hotplug, cancellation delivery, and OOM paths were not
executed.

The pinned reference's `size = saturating_mul(sectors, logical_block_size)`
formula is intentionally preserved; Linux's sysfs size counter uses 512-byte
units. This is reference-record parity, not a claim of physical byte
geometry on 4KiB-logical-sector devices. Correcting that shared behavior
requires a separate owner decision and coordinated reference refresh.
The implementation bounds counter reads at 4 KiB, treats invalid UTF-8
as absent, parses ASCII sysfs text, and passes allocation/cancellation
failures upward. It retains raw kernel name bytes; the Rust reference uses
lossy string decoding for names. No blanket parity claim for non-ASCII
malformed synthetic inputs or hostile filesystem roots follows.

## Reproduce

Set ZIG to the existing BPOZ launcher path with its verified 0.17.1 payload
environment. Use dedicated cache directories outside the checkout and
source revision given above. To avoid building the entire fleet, compile
from the complete `libs/sys/src` tree and exact `libs/sys/tests/linux_test.zig`.
Run in a writable disposable source copy, not a live sysfs directory.

```sh
"$ZIG" version
"$ZIG" fmt --check libs/sys/src/linux/block_discovery.zig libs/sys/src/linux.zig libs/sys/tests/linux_test.zig
"$ZIG" test -target x86_64-linux-musl -OReleaseSafe --test-filter 'block discovery' --dep sys -Mroot=libs/sys/tests/linux_test.zig -Msys=libs/sys/src/root.zig
cp "$EVIDENCE/independent-block-discovery.zig" independent-block-discovery.zig
"$ZIG" test -target x86_64-linux-musl -OReleaseSafe --dep sys -Mroot=independent-block-discovery.zig -Msys=libs/sys/src/root.zig
```

The output evidence is retained independently of ephemeral compile caches.
BPOZ-106 remains claimed/open; the currently verified slice is the
read-only discovery package API only.
