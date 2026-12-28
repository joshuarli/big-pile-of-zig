# Ziglint ignore rationale must not select rules

Candidate issue: `ziglint: terminate ignore rule lists at -- before rationale`.
Exact baseline `9decd4a6cbade1e78235ef3d85b0fccfa15f2ba6`; source candidate
`445f86cd52f7e71e1b72795c1bd8f9bbe2f7b5eb`, Linter blob `20fc5bdd972d0c4b4837d948c9ff54b51e46fa7b`.

## Reproduced behavior

The existing parser tokenizes the complete ignore list including the customary
`-- rationale`. A rationale containing an ordinary word `all` becomes a
blanket wildcard; a rule identifier in explanatory prose becomes an additional
selector. On range-end comments a rationale can also close a separately
nested rule range. This is a false-green correctness defect, not a policy
change. The fix stops selection at the existing standalone `--` delimiter
and leaves explicit masks, explicit wildcards, bare block markers and
unknown-token refusal unchanged. No new suppression capability was added.

Baseline exact native static ziglint, source
`d5d78f073c26db562b1b0c82d12f43aa2776ed2f`, binary SHA-256
`e78e339e68e398ce6a66841e0636e73072740b35d9e1ef50adf1fef043c67954`,
ran actual CLI fixtures with `--only Z014 --only Z031`; the same fixtures are
embedded in the candidate's unit tests. Counts are (Z014,Z031):

| Control | Actual old CLI | Required candidate |
| --- | --- | --- |
| plain Z014 | (0,1), exit 1 | (0,1) |
| Z014 -- all ... | (0,0), false exit 0 | (0,1) |
| Z014 -- ... Z031 | (0,0), false exit 0 | (0,1) |
| explicit Z014 Z031 | (0,0), exit 0 | (0,0) |
| explicit all -- reason | (0,0), exit 0 | (0,0) |
| empty mask -- all ... | (0,0), false exit 0 | (1,1) |
| range rationale word all | (1,1), exit 1 | (1,2) |
| range end rationale Z031 | (2,2), exit 1 | (2,1) |

Old raw fixture SHA-256 and combined log SHA-256 (empty diagnostic logs share
SHA-256 `e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855`):

```text
e068aff2051f66f3a68a75c363f20d6d415a42c7ece3997c284e9868304bdc28  plain fixture
bc130e4f13c777ddf19a5a252b4aa6f9bb998c6c699ad5e8ad84efdc6a4bd708  plain log
ba6aca8ff8ca760ff43667351b2ac9a5ea8f165a24fbf6a681ea0215e4710c8f  reason_all fixture
d27686e65f735c8e75607b39282b1752efb5b1f2898b45abd3cec28bda50fce0  reason_rule fixture
0ceec2ed02a5bef7ffa1918882c9c70c7e49d300a0a6404586c94497c7b45328  explicit_both fixture
7ea85d5838dfc777cd76585cea1bb91e28502e26ba7b69387f56bd01f70446b4  explicit_all fixture
ee27127aad0b6e08c86307ee8c22d38230aa470efea22540927d55fee8d23955  empty_reason fixture
4a552a6c55f532e4255eb17951251ef68209dec8b489f39b40a0cd722307e376  range_reason fixture
52bade8ba7e34e66f43e9b3d6f9dc551e4b6c55ab926889922a2c7b2aee88024  range_reason log
99c31a43ea119698b967b4397899211cc1ff1a79189ff2033dd845860d194ada  end_reason fixture
ddd83d3844bdfea3b8a7c3a4e7dfc18b39db6253e6418a108c8979ebe46444bf  end_reason log
```

## Actual native focused qualification

The exact formatted parser source (pinned `zig fmt --check` exit 0) plus
the independently staged, nonoverlapping deinit-contract regression test
(source `0dbae98e20c889ac00005228f892232b45619850`) produces exact
Linter blob `bc4a2faca3963d9eea49503bded72d23ddd35e03`, SHA-256
`af2c0794e17190a17cc9f271c3018b3b94c031e28806a80c46b925d7dc439c41`.
All other ziglint sources and the stdx module are from exact baseline.
The actual launcher Git blob
`bc758a6e98254a97f0bf2bfa6177c7a3ac09a9ab` verified the pinned Zig
0.17.1 payload tree
`aa10ce205950818f20af75b6a34c9b1adeca1e0badb976377a2e37fe0bdde051`.

With an isolated compiler cache:

```text
./zig test -target x86_64-linux-musl -O Debug \
  --test-filter "inline ignore" --test-filter "Z030" \
  --dep stdx -Mroot=tools/ziglint/src/Linter.zig -Mstdx=libs/stdx/src/root.zig
```

Actual native execution: **40/40 passed**, including both new rationale tests
(eight controls), prior single-line/range/nesting/bare/unknown/wildcard tests,
and every selected Z030 lifetime diagnostic test. Static ELF binary SHA-256
`c6eb4a38835c4246ea66178bc80b87f333a2ebf6080eae719e0cda94471c7626`;
actual log SHA-256
`fd934216b0f934e2d93f84912fcdb3bc97680eee27e6ecba741c2125d560c2c2`.

Full native ziglint package suite and integrated fleet gate still required.
This standalone parser issue is not represented as a previously existing
BPOZ TODO; no new generic suppression policy, no change to catalog, no claim
of a full qualification run or macOS/ARM64 behavior.
