# Focused counter module qualification

The executable compiler was verified as pinned Zig 0.17.1; its complete
installation payload SHA-256 was
`aa10ce205950818f20af75b6a34c9b1adeca1e0badb976377a2e37fe0bdde051`,
exact as the BPOZ launcher pin. The module was tested in a private scratch
tree importing the actual `ir.zig` from a0989, not an opcode mock.
`zig ast-check` and `zig fmt --check` succeeded for the counter module.

```text
zig test -lc -O ReleaseSafe --test-filter 'counter ' --test-filter 'observer writes' --dep zxsh_options -Mroot=src/eval_counts.zig -Mzxsh_options=off.zig
1/3 counter snapshot records events, opcode counts and slot classes...OK
2/3 counter arithmetic saturates and off-build hooks are no-ops...OK
3/3 observer writes a fresh enabled record and never overwrites one...OK
All 3 tests passed.

zig test -lc -O ReleaseSafe --test-filter 'counter ' --test-filter 'observer writes' --dep zxsh_options -Mroot=src/eval_counts.zig -Mzxsh_options=on.zig
1/3 counter snapshot records events, opcode counts and slot classes...OK
2/3 counter arithmetic saturates and off-build hooks are no-ops...OK
3/3 observer writes a fresh enabled record and never overwrites one...OK
All 3 tests passed.
```

The test creates a real fresh Linux JSON receipt only in the ON build; a
second attempted write cannot replace it; the OFF build receives the same
environment selector and creates no file. The exact full application has
not been compiled with these hooks, and no claim of feature-off product
binary equivalence, actual production counters, native full graph or
performance is made.
