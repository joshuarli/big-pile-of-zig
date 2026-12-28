# BPOZ-106 read-only native block observations

This packet qualifies an isolated Linux host adapter and preserves a narrow
evaluator dispatch patch for convergence. It does not qualify a full ZXSH
application, real block-device access, hardware, privileged operations,
Linux/ARM64, or promotion.

## Exact inputs and outputs

- Frozen evaluator donor: `a0989daa534cfb2faf99ebbcbb8dd8b12c4f9d35`;
  original `apps/zxsh/src/eval.zig` blob
  `52217b7601a38eb3019f33b639be5fb0b649403d`.
- Pure foundation: partition adapter code stage
  `6db7f113725e7bca2c21fdbdcdf96c4d622e84f5`; signature scanner
  `f70de6d8f4ca0d287ff96e951cbe533fce5b790d`; previously generated fixture
  `1fca5b811f205879a5153155c24be47b6de77b02` from 92 actual reference rows.
- Tested host module `7e03e8e341428fc1cad0627f5cd26dd40213db4e`.
- Evaluator patch `366133dbfba727daf9e535ff60f39865565d9933`; applied to
  exact donor it creates `dd1a4fd6f6f3db5b4fa49dddaf14806768d78717`.
  Convergence owner applies this patch only, preserving independently changed
  evaluator branches; no actual evaluator execution is claimed.
- Zig 0.17.1, exact launcher stable extracted payload SHA-256
  `aa10ce205950818f20af75b6a34c9b1adeca1e0badb976377a2e37fe0bdde051`,
  ReleaseSafe native x86_64-linux-musl.
- Published b29303014 Rust XSH binary SHA-256
  `4c98d578490d755316c8922bc7d582004b96dd26af490d204b3b36361b0b016f`.
  `src/modules/linux/block_control.rs` blob
  `00ef3a272cc28c635c6582296c33a1e60cdaf899`.

## Executed results

- Native host tests **3/3**: actual private regular file with XFS/ext/swap
  signatures; short EOF remains false; symlink path follows target; ordinary
  file and symlink info give ENOTTY; missing gives ENOENT; invalid directory
  and unread FIFO are refused as non-file; link loop gives ELOOP. Mocked
  fixed ABI query order checks four individual first-error stages, successful
  struct, invalid sector, overflow and nonzero read-only flag. No real
  block-device ioctl succeeds or is exercised.
- Independently replayed **92/92** previously observed actual Rust oracle
  cases through real opened native sparse regular files, including GPT
  checksums, malformed headers, multiple swap and Btrfs offsets, 256 GiB
  sparse location, and short images. Every offset/type/kind/magic matches,
  order and count match, size and fixture patches unchanged. This uses the
  host adapter, not the old in-memory fixture reader. The test driver only
  creates a private fixture, never opens external device nodes.
- Fresh b293 diagnostic receipt **12/12** successful oracle executions,
  covering both operations on regular file, symlink, missing path, directory,
  unread private FIFO and symlink loop. Rust reports ENOENT=2 (NotFound),
  ENOTTY=25 ("Not a tty (os error 25)") and ELOOP=40 ("Symbolic link loop
  (os error 40)") under musl, respectively. The host adapter native tests
  assert matching errno/nonregular messages; the staged evaluator uses the
  existing hostFailure/failureValue path for exact message/facet construction.
  Full application integration parity is not yet executed.
- Pinned Zig formatting and retained pinned ziglint (actual host module)
  clean; exact patched evaluator AST clean. Initial compile found pinned
  Zig's Linux libc fstat alias is void; corrected to descriptor-relative
  libc statx as used by existing evaluator. Lint found deprecated
  indexOfScalar; corrected to findScalar and reran both native test roots.
  Initial diagnostic harness used removed error.kind; corrected to supported
  errno/message/NotFound facet and reran all 12.

Receipt SHA-256:
```
a71664a9ade26d12ca8a81d19b7759faeb989580ec87429eca2201fe8f4b953d  host-test.log
8a929fea25f208092cd886d89bbe2cd9bbbf161dc5051082a0b5a169cc255552  file-replay.log
d9ed5af1fc5f7888bdb65fbb9cb50fe95223561fe507c25c3d671042f9baa5fa  error-oracle.json
```

## Reproduction

From a scoped checkout containing exact candidate source, use the repository's
verified pinned launcher; set the following shell variables to revision-bound
paths: ZIG, SYS=libs/sys/src, HOST=apps/zxsh/src/host_block_observe.zig,
EVIDENCE=this directory, REFERENCE=published b293 binary. Copy the exact
`$SYS/linux/device_signatures_fixture.zig` to a private fixture.zig (avoids
Zig module identity overlap). From a private working directory:

```sh
"$ZIG" test -OReleaseSafe -target x86_64-linux-musl -lc --dep sys \
  -Mroot="$HOST" -Msys="$SYS/root.zig"
"$ZIG" test -OReleaseSafe -target x86_64-linux-musl -lc --dep host --dep fixture \
  -Mroot="$EVIDENCE/regular_file_oracle.zig" --dep sys \
  -Mhost="$HOST" -Mfixture=fixture.zig -Msys="$SYS/root.zig"
python "$EVIDENCE/error_oracle.py" "$REFERENCE" > error-oracle.json
```

The host adapter opens readonly+CLOEXEC+NONBLOCK, follows existing descriptor
type semantics, streams fixed-size recognition probes using the pure scanner,
and uses only fixed read-only block geometry queries. Signature reads assume
immutable-size source geometry, as the pure scanner's documented contract;
real concurrent image growth, device geometry query error order, physical
hardware semantics and full native application must be qualified separately.
The existing fake branches are unchanged and still explicitly reject
unsupported fake block operations. No wipe, swap activation, mount, loop,
device mutation or external effects. Block discovery remains held: Rust's
stream snapshots sorted names, then reads per-device attributes on each pull;
the current pure library performs eager snapshots. An eager wiring would
silently change live observation timing and is not promoted.

Convergence should register the host module in existing app test roots and
apply eval.patch against the current reconciled source, then run selective
actual ZXSH ordinary-file and fake-refusal tests on the pinned full product,
before considering physical-device gates.
