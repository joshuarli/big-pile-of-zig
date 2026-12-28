# BPOZ-17: SSH curated lint debt

Exact baseline `9decd4a6cbade1e78235ef3d85b0fccfa15f2ba6`; source candidate
`6b7dba340443558ed1e7a68cfe96d956899b168b`. The entire 28-file `libs/ssh/src`
scope was extracted from the revision-bound public archive; all 20 changed
candidate source blobs were independently matched to the base via GitHub's
contents API and to the locally linted candidate by exact Git object identity.

The native Linux x86-64 static ziglint executable reused from #215 has SHA-256
`e78e339e68e398ce6a66841e0636e73072740b35d9e1ef50adf1fef043c67954`.
Pass the pinned Zig 0.17.1 library explicitly:

```text
NO_COLOR=1 ziglint --zig-lib-path PINNED_ZIG_LIB --verbose ARM/libs/ssh/src
```

No rule ignores, selection or fixes. Both arms built a module graph; no
fallback to simple lint. The generated sshz_build_options module is not a
source-path module, and has no explicit source-path mapping in this scope.

| Rule | Baseline findings | Candidate findings |
| --- | ---: | ---: |
| Z010 inferred initializer | 7 | 0 |
| Z011 deprecated API | 71 | 0 |
| Z012 public signature names private type | 2 | 0 |
| Z030 deinit invalidation | 2 | 1 |
| Z036 direct test assertion | 55 | 0 |
| Z037 unused declaration | 2 | 0 |
| Total | 139 | 1 |

Both full-scope invocations exit 1; the candidate retains exactly one
production Z030 finding at `sshz.zig:1003`. Raw log SHA-256 (including timings
and paths, not performance claims):

```text
5fff008cb19f5633677ec14cd5110f425159779f6dec5eb6fbd746c72a9997d7  baseline
83fe9ced25d57b99020707618e6090afc8e0f609ec55659b3ec6fbe77f038157  final candidate
```

The pinned formatter's `fmt --check src` reports the same five pre-existing
files on both arms: key.zig, protocol.zig, server_session.zig, sshz.zig and
test.zig. The changed AES file is formatted and introduces no additional
failure.

## Semantics and remaining debt

- Pinned std aliases and wrappers were checked in the actual Zig library.
  Notably lastIndexOf aliases findLast, not find: the direction of host-pattern
  parsing is preserved.
- Pinned copyForwards copies exactly source.len bytes and allows left overlap.
  The 21 larger-destination test calls now explicitly slice the destination to
  the same transferred length. The three existing exact-slice production
  copies use @memmove. The added channel test checks zero, partial and complete
  consumption, overlap, retained data and zeroed consumed tail.
- Binary fixtures use expectEqualSlices rather than string diagnostics; text
  fixtures use expectEqualStrings; typed state assertions preserve the same
  tag and payload comparison under pinned std.testing.expectEqual. No expected
  test values or existing assertions were removed. Dead, commented-only AES
  trace aliases and trace comments were removed, not active trace behavior.
- TraceLevel becomes nameable within its existing internal module because it
  already appears in public function signatures; the SSH root does not gain a
  new export.
- The test fixture's deinit invalidates its consumed state after clearing
  keys and deinitializing its endpoint. The public SshzImpl.deinit is
  intentionally different: it establishes a terminal, scrubbed state and is
  idempotent. The pre-existing test "deinit zeros both buffers" inspects those
  buffers afterward, and the deadline fail-closed test exercises repeated
  deinit. Writing undefined would violate these contracts. Preserve the
  specific Z030 debt until an explicit rule/contract design can represent this
  invariant; no exemption, test change or semantic weakening was made.

Native SSH tests, key parser safety, the required peer/rekey gates and actual
root lint remain mandatory. The five clean rule categories may be removed from
the curated catalog only after the integrated native gates qualify this source;
the remaining production Z030 debt stays explicit. This source receipt makes
no claim about native execution, performance, macOS, ARM64 or allocation
coverage.
