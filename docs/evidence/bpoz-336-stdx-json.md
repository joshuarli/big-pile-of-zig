# BPOZ-336: compile-time JSON escaping

- Baseline: `e5cf0eae5a22092e9033cd3f337409a6ecf9b39c`
- Candidate: `f2c1b408388fdfe7ed1c53017ff36eea6d6ae00e`
- Candidate source blob: `ab51514f2a42d225d001be3d3fa077bc66677077`
- Zig 0.17.1: exact extracted stable payload tree digest
  `aa10ce205950818f20af75b6a34c9b1adeca1e0badb976377a2e37fe0bdde051`;
  BPOZ's verified launcher, candidate-prefix mode.
- Native x86-64 Linux musl, LLVM, ReleaseFast.

The old `comptimeString` implemented the JSON escape spellings, valid UTF-8
copying, and one-byte replacement rule independently. Both modes now use
the same writer implementation: the compile-time path owns one fixed buffer
of `2 + 6 * input_length` bytes, then freezes only the written prefix.
This removes one implementation and 28 production lines (13 lines net
including a regression test), without changing the public signature, runtime
writer routines, or dependencies. The fixed buffer cannot run out of space:
two quotes plus no more than one six-byte escape per input byte.

The baseline and candidate stdx JSON and UTF-8 source blobs were identical to
their corresponding checked-in objects. Exact source under test can be copied
into sibling `BASELINE` and `CANDIDATE` folders (only `json.zig` and `utf8.zig`
are needed). Both baseline files are content-identical to the same files at
the earlier BPOZ-336 inventory pin.

## Result

- `./zig fmt --check CANDIDATE/json.zig` passed.
- `./zig test -fllvm -OReleaseFast -target x86_64-linux-musl BASELINE/json.zig`:
  16/16 passed.
- Same candidate command: 17/17 passed; new independent literal expectation
  exercises malformed UTF-8, control bytes, escapes, and 96 worst-case bytes.
- External deterministic oracle below: 509 independent exact byte cases,
  20,617 source bytes, all 256 one-byte inputs, deliberately ill-formed and
  incomplete multibyte sequences, SIMD boundaries, seeded mixed input and
  long literals. The exact same generated Zig harness passed 2/2 on both
  baseline and candidate.
- Oracle receipt SHA-256:
  `44e380d593701ca48ff261a52685c763a3f62efc5033b9ce4edad4623638f4a7`.
  The digest covers each row's little-endian input length, input bytes,
  little-endian expected length and expected bytes, in order.
- No whole-fleet, Darwin, Linux ARM64, or compilation-time speed claim.
  Runtime encoder routines are unchanged; no runtime benchmark was run.

## Generate the independent fixture

Save as `oracle.py`. The Python fragment is only the evidence generator,
not a package, build, or production dependency. UTF-8 validity comes from
Python's strict UTF-8 decoder; the lexical escape spellings are explicit.

```python
from pathlib import Path
import hashlib
import json
import random
import sys

p = Path(sys.argv[1])
a = bytes
tricky = [b"", b"\x00\x1f\x7f", b"\xc0\xaf", b"\xe0\x80\x80", b"\xed\xa0\x80",
          b"\xf0\x80\x80\x80", b"\xf4\x90\x80\x80", b"\xc2", b"\xe1\x80", b"\xf0\x90\x80",
          b"\xf4\x8f\xbf\xbf", b"\xed\x9f\xbf", b"\xf0\x90\x80\x80", b"\x80\xbf\xff",
          b"\xe2\\", b"\xe2\nA", b"\xe2A\x80", "aĝ€🫠\"".encode()]
cases = [a([i]) for i in range(256)] + tricky
for wall in [15, 16, 17, 31, 32, 33, 63, 64, 65]:
    for tick in tricky[2:]:
        cases.append(b"A"*wall + tick + b"~")
rng = random.Random(0x336)
for size in [2, 3, 8, 15, 16, 17, 32, 33, 64, 129, 512]:
    for _ in range(8):
        cases.append(a(rng.randrange(256) for __ in range(size)))
cases.extend([b"\x00"*1024, b"a"*4096, "\uffff💾".encode()*360])
special = {0x5C: b"\\\\", 34: b'\\"', 9: b"\\t", 10: b"\\n", 13: b"\\r"}
def oracle(data):
    out = bytearray(b'"')
    i = 0
    while i < len(data):
        x = data[i]
        if x in special:
            out.extend(special[x])
        elif x < 32:
            out.extend(f"\\u{x:04x}".encode())
        elif x < 128:
            out.append(x)
        else:
            step = 2 if 192 <= x <= 223 else 3 if 224 <= x <= 239 else 4 if 240 <= x <= 247 else 1
            chunk = data[i:i+step]
            try:
                chunk.decode("utf-8", errors="strict")
            except UnicodeDecodeError:
                out.extend(b"\\uFFFD")
            else:
                out.extend(chunk)
                i += len(chunk) - 1
        i += 1
    return bytes(out+b'"')

def literal(b):
    return '"' + "".join("\\x%02x"%v for v in b) + '"'

rows = [(data, oracle(data)) for data in cases]
for _, rendered in rows:
    assert isinstance(json.loads(rendered), str)
table = "\n".join("    .{ "+literal(i)+", "+literal(o)+" }," for i,o in rows)
test = """const std = @import("std");
const encoder = @import("json.zig");
const Lock = struct { []const u8, []const u8 };
const cases = [_]Lock{
""" + table + """
};

test "frozen independent Python UTF-8 parity" {
    @setEvalBranchQuota(6000000);
    inline for (cases) |pair| {
        try std.testing.expectEqualStrings(pair[1], comptime encoder.comptimeString(pair[0]));
    }
}
"""
for arm in ("baseline", "candidate"):
    (p/arm/"parity.zig").write_text(test)
h = hashlib.sha256()
for data, rendered in rows:
    h.update(len(data).to_bytes(4, "little"))
    h.update(data)
    h.update(len(rendered).to_bytes(4, "little"))
    h.update(rendered)
print(f"{len(rows)} oracle rows, {sum(len(i) for i,o in rows)} input bytes, receipt SHA256 {h.hexdigest()}")
```

From the pinned launcher, run both arms of the generated test:

```sh
python3 oracle.py SCRATCH_ROOT
./zig test -fllvm -OReleaseFast -target x86_64-linux-musl \
    SCRATCH_ROOT/baseline/parity.zig --test-filter 'frozen independent Python UTF-8 parity'
./zig test -fllvm -OReleaseFast -target x86_64-linux-musl \
    SCRATCH_ROOT/candidate/parity.zig --test-filter 'frozen independent Python UTF-8 parity'
```
