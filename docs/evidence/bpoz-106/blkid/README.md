# BPOZ-106 read-only blkid metadata tag qualification

Pinned reference b29303014: `src/modules/linux/block.rs` blob
`b286542d6fe6a72109d7b8781fac0c1df74087f0`, plus tag constants in
`src/modules/linux.rs`, record/error wrapper in `src/modules/linux/api.rs`
blob `38e02484c2f4d4533af786a012e730c5f72135a0`. Published executable
SHA-256 `4c98d578490d755316c8922bc7d582004b96dd26af490d204b3b36361b0b016f`.

This is the distinct historical shallow `linux.blkid` metadata contract,
not the strict checksummed signature scanner: swap first (native page
offset), then ext, XFS, VFAT, Btrfs, ISO9660, squashfs. Only swap read
errors propagate; other filesystem probe IO errors are suppressed.
Independent table hint reopens the path and uses superficial 512-byte
GPT/DOS magic. GPT disk GUID populates existing part_entry_uuid field,
including empty nil UUID. Fixed buffers bound metadata probe work.
Existing source.lossyUtf8 codec handles raw labels; trim and empty rules,
GUID byte order, lowercase UUID and uppercase FAT serial match reference.
No new parser dependency or external process in product.

## Tested exact sources

- Base sys integration `bfa02b2fc13f26bc9082b97c6e1a3733f0644ce1`.
- `libs/sys/src/linux/blkid_tags.zig`
  `f0a41acae40b00ff763ed2985adf82a4a7f03294`.
- `apps/zxsh/src/host_block_observe.zig`
  `661e5ca42f92226379702344d5e7b926144ce102`. The prior qualified
  observer blob `7e03e8e341428fc1cad0627f5cd26dd40213db4e` is otherwise
  retained; new metadata reader reuses its exact readonly opener and
  positioned Reader, without modifying strict scanner or info behavior.
- Existing codec source `060555f25856acf3a21b6f0733771bf4fb2c5168`.
- Exports `a35114835dbd78606c111e9cacfc6fc60d8af035` and storage test
  registry `29cd02a0ed4df4936efeae268b2020c4fa5991fc`.
- Narrow evaluator patch `ee2d39a45e635eb7c44f74059dd6fcdbece5916d`
  from last exact BPOZ106-only combined evaluator
  `912bb02e74db4349dce6ab745e2e2d4ea27baf65` produces
  `4a58d035a3b58c4d6600396a46fc4dd0016775a7`. This source AST passes;
  full application integration remains held. Apply only patch hunks to
  latest reconciled evaluator, not entire old base.
- Generated synthetic fixture `d229b92e50273a86c090f94beb14271d20d2e564`
  and exact native replay driver `a0da1d64025916cbd1616297fbc36d87448287d7`.

## Actual native proof

Stable Zig 0.17.1 verified launcher payload SHA-256
`aa10ce205950818f20af75b6a34c9b1adeca1e0badb976377a2e37fe0bdde051`,
native x86_64-linux-musl ReleaseSafe. Actual image fixtures only private
owned ordinary regular files, native page size4096, max131584 bytes and
600414 total logical bytes. The reference performed 59 successful actual
regular-file probes plus private missing path. Native isolated host then
recreated the exact synthetic patches and matched **59/59** all five
fields, including 20 empty, 8 XFS, 8 VFAT, 7 ext2, 5 ext4, 5 swap,
3 ISO9660, one each squashfs/ext3/Btrfs; 12 DOS and 5 GPT hints, remaining
42 no table. Both reference and native replay assert full fixture bytes
unchanged; no actual images or private paths are stored. Missing-path
reference returned errno2, exact message and NotFound facet; native
host leaf confirms same errno through shared evaluator diagnostic path.

- Native host test **1/1**, actual private regular XFS/GPT shallow hint
  including deliberate malformed GPT rejection by the strict scanner,
  plus nonexistent path.
- Native oracle test **1/1**, all **59/59** expected rows, complete bytes,
  size/type unchanged.
- Pure read-error policy **1/1**, six cases: swap IO error, short magic,
  short swap label, secondary read fail with subsequent squashfs,
  metadata below page skips swap probe, invalid page rejected.
- Exact final formatting, actual pinned ziglint, frozen patched evaluator
  AST clean. Initial fixture test used old repeat syntax; changed to
  fixed @splat. Lint flagged two deprecated std.fmt.bufPrint calls; replaced
  with std.mem.print and reran all native proof on exact final source.

Receipts SHA-256:
```
668e0b17e2cb7c232ad691e0590be3bdad4b019ec231da6ef5c457c9ab1ae130  oracle.json
04e4015f1918cb80d74bc5f61850d55b2bb3310ffe35018bc2c72e9726d25e4a  host-test.log
1b954d127b6ad120e1d8e9758f7f0624849f1843b7406c26cf3998f6b4300eac  replay.log
40074082b089d8511e245f454a4ed42b5e9b1e986a66ba049e24171c8f6777db  pure-test.log
```

## Reproduction / integration

Use the verified repository pinned launcher and exact candidate code from
a private working directory: ZIG, SYS=libs/sys/src, HOST=apps/zxsh/src/
host_block_observe.zig, EVIDENCE=this directory, REFERENCE=pinned b293
binary, all absolute scoped paths. Use the committed synthetic fixture
or regenerate with oracle.py and pinned binary on the same page-size host
then zig fmt fixture.zig. Only focused filters are run here.

```sh
python "$EVIDENCE/oracle.py" "$REFERENCE" fixture.zig oracle.json
"$ZIG" fmt fixture.zig
"$ZIG" test -OReleaseSafe -target x86_64-linux-musl -lc \
  --test-filter blkid --dep sys -Mroot="$HOST" -Msys="$SYS/root.zig"
"$ZIG" test -OReleaseSafe -target x86_64-linux-musl -lc \
  --test-filter blkid --dep host --dep fixture \
  -Mroot="$EVIDENCE/native_oracle.zig" --dep sys -Mhost="$HOST" \
  -Mfixture=fixture.zig -Msys="$SYS/root.zig"
"$ZIG" test -OReleaseSafe -target x86_64-linux-musl \
  --test-filter blkid "$SYS/linux/blkid_tags.zig"
```

This follow-up branch is independent of the in-flight post218 reference
convergence. Reconcile only the exact new pure module, exports/registry,
host observer extension, and narrow eval patch; no replacement of entire
old tree. Existing fake operation unchanged. Regular files and descriptors
use read-only access; special streams such as FIFO are refused rather
than reproducing reference's potentially blocking File::open behavior,
an intentional safety limit. Directory reference behavior remains
unclaimed beyond source-level policy; no actual block device/FIFO,
mount, swap activation, namespace, privilege, signal or global process
operation was executed. Stable regular-file semantics verified, concurrent
path races/real-device behavior, ARM64 and full integrated ZXSH runtime
remain held.

The separate `shutdown-retention-hold.md` records why ambiguous reused
process-group identity is not a safe supervisor parity change.
