# BPOZ-106 regular-file-only mkswap adapter

Pinned b29303014216eda9e3ec3625f37d1b89d9003c34
`src/modules/linux/real/device.rs` blob
`cd1a180735c6e1ade0ce81bf31ca13dac7f90e24`, functions
`write_swap_header`, `device_size`, `fill_random`. Published executable
SHA-256 `4c98d578490d755316c8922bc7d582004b96dd26af490d204b3b36361b0b016f`.

Frozen ZXSH had no real linux.mkswap implementation. This adapter deliberately
supports only regular-file images; descriptor type is checked before entropy
or writes, nonblocking readonly-type inspection after RDWR open, no
creation/truncation. Physical block or other special-file writes explicitly
remain refused pending the separate device gate. No swap activation or
real-device qualification claim.

The pure original swap_layout bytes, endian, flags, zero prefix, header,
magic, gap and trailing byte semantics are unchanged. New demand-driven
entropy seam validates page/size/on-wire u32 last-page limit before entropy,
followed by three ordered writes and one synchronization. A first write
or sync error stops immediately, no fabricated rollback. The adapter uses
actual secure entropy (unformatted 16 bytes), fixed positional writes and
fsync; Rust's File::flush before sync_all is not a separate buffered write.
Secure entropy failure is explicit, never an insecure fallback. The
existing prior pure overflow hardening (reject instead of truncating an
unrepresentably large area) remains intact.

## Exact tested source

- Independent follow-up base `15f3e1fe64a39629faf7d66bc0479a3993173405`
  (qualified blkid source packet).
- Pure `libs/sys/src/linux/swap_layout.zig` previous
  `ab6f490d16eb2b44028f181d100374089b3ec632`, final exact tested
  `bbe554b4afc29eb7f1187356270ecc464b171a53`.
- New native `apps/zxsh/src/host_swap.zig`
  `0f1432521202b15da2a0d7fe9252f142111decd2`.
- Detached app patch `bf5bcb99599f80a59df30b50b90abebbb54d97c8` from
  prior BPOZ106+blkid evaluator `4a58d035a3b58c4d6600396a46fc4dd0016775a7`
  -> `5f396a3b4c76af41ab282d567ffefa9e16f0592e`, and prior app test registry
  `d98ae63076ccd8e7ab5e0110932333ce5a5c644c`
  -> `00fb6914656833a63d40d07bca655077fc7229dd`.
  Apply only scoped dispatch/import/test hunks to current future graph,
  not whole old evaluator. Fake path and other operations unchanged.

## Actual focused native receipts

Verified Zig0.17.1 stable launcher payload
`aa10ce205950818f20af75b6a34c9b1adeca1e0badb976377a2e37fe0bdde051`,
native x86_64-linux-musl ReleaseSafe, page4096.

- Reran prior exact source-bound actual published Rust regular-file oracle
  from `wip/bpoz-106-swap-layout`
  `d8e94d4b89c0603f5af750e2594ada09e4d8b366`, original
  `docs/evidence/bpoz-106/swap-layout/oracle.py` SHA-256
  `34ee909566ce46f2206e8965883b697c970b887f40b8fef08c17c8e6a57e495a`.
  Actual **8/8** repeated rows, byte-identical normalized prior receipt,
  SHA-256 `9a328af09a1cb98bcd5a9aae8f8a39b72e35dc0f6600deaf5184fa05d5e97641`.
- Actual native host **1/1** test replays all **8/8** complete image
  SHA-256 values and three exact small-area failure messages, verifies
  inode, nlink=1, file type and size unchanged (all regular, newly created
  according to exclusive private test path); five success UUID regions
  normalized only at bytes1036..1051, all other bytes verified, plus
  private missing path ENOENT.
- Pure **10/10** tests (five swap including new seam, five prior strict
  signature scanner), all existing page sizes/bounds, old pure oracle,
  entropy demand counts (invalid geometry/size/overflow no entropy),
  forced entropy failure, each of three ordered writer errors and final
  synchronization error, success trace. No mock operation reaches a
  system device.
- Exact pinned formatting, actual ziglint, evaluator and app test registry
  AST clean. A test-only compound assert was split to satisfy Z016 and both
  native test roots rerun on final exact source.

Receipt SHA-256:
```
9a328af09a1cb98bcd5a9aae8f8a39b72e35dc0f6600deaf5184fa05d5e97641  oracle.json
7579cc1a5ed74b9e787e064bbb5eb7b35b5d26b2f5793e332c24a8229d3b7064  host-test.log
0d33def28a071c2e48ac4106ed7d4dd8e21ace5c0f60cb9c0ac2a9f18418f0a7  pure-test.log
```

Reproduce using the existing oracle script from the prior durable packet
and exact pinned binary, a private working directory, verified launcher
ZIG, SYS=libs/sys/src, HOST=apps/zxsh/src/host_swap.zig:

```sh
python "$PRIOR_ORACLE" "$PINNED_REFERENCE" oracle.json
"$ZIG" test -OReleaseSafe -target x86_64-linux-musl -lc \
  --test-filter mkswap --dep sys -Mroot="$HOST" -Msys="$SYS/root.zig"
"$ZIG" test -OReleaseSafe -target x86_64-linux-musl "$SYS/linux/swap_layout.zig"
```

No actual block device, symlink, FIFO, mount, loop attachment, swap
activation, privilege or external host path was used in tests. No
unqualified full-app/ARM64/real-device or promotion claim. Preserve
actual device refusal until separately validated, and maintain in-flight
convergence ownership.
