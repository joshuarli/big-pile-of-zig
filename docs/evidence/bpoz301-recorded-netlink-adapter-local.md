# BPOZ-301 recorded netlink adapter — standalone native qualification

**Five new adapter units and eight unchanged pure replay units passed on native Linux x86-64 static musl.** This does not qualify the evaluator adapter integration or any original parity ID.

Exact source `stage/bpoz301-netfake-adapter-source-de4b2a8` at `bea9ba14d7da35c27e082ef357c04ff08853e8cb`, tree `4c32adc1aeee15d0988d7aa4ba4c800a4ec19505`. Postimages eval blob `6a411590f14a8db81a693f46dae57d943062493a`, adapter blob `34cf40dbd04bd7a8755a3d79824a9b55834c9db4`. The earlier pure fixture parser/registry blob `12564e65058c01b62006b9d5d8c9a90d238a5b7a` and ACK wrapper `e5b047291ff4b69bac4f7b78602c3dd09b10580d` remain unchanged from standalone 8/8 run 52670953599. Three independent source-review cycles corrected NUL truncation, private/exposed descriptor number reuse, secondary raw descriptor escape paths, and mutation-lock/boxing boundaries. Pinned Rust fake.rs blob 93ebefd53c6392a14351e1da554d48fc000ef165 and route-request.rs blob 10ab2e5ba089ba02b8adcb736d048e422f9f32ab preserve intentional recorded semantics rather than importing stricter live socket restrictions.

| Native unit product | Exact result | Binary bytes | SHA256 |
| --- | --- | ---: | --- |
| Adapter | 5/5, 0 skips | 5,321,736 | af8b6a5d8e243311d2dcd2975d1bfbb7802db6b04394c2e50fb6f7c38a8fb09a |
| Pure replay | 8/8, 0 skips | 5,426,760 | 5c549ed8b5b9848d4acc52c418207fa9075cd82e17d7c99528b86778a9586997 |

Actual pinned Zig 0.17.1 payload directory digest aa10ce205950818f20af75b6a34c9b1adeca1e0badb976377a2e37fe0bdde051 rehashed; compiler SHA54e29a48fdfb0bc37d4252742b8a9d21112e9f7a1e578236dd321a022e6a5a35. Both products verified ELF64 x86-64, no PT_DYNAMIC or PT_INTERP; controller/build/run all zero. Independent readback recomputed every one of the 40 exact Git blob and content digests, both executable bytes, ELF program headers and all 13 exact test names, not merely runner banner. Full raw source receipts, first failure and final test logs, exact statuses and hashes are adjacent in JSON.

The narrowly authorized generated-directory proof first stopped honestly with incomplete 37-file source closure: both compiler statuses 1, identical raw missing `ast.zig`/`source.zig` diagnostics dfbe5fb7467db6a088dabed90ee331be3427f7ceca30256304f3e616dcf7ad83, zero executables, zero executions. Recursive literal-relative import audit identified exactly three additional files: ast c8b2954033472893c62a25b631b40941dc2a22fd, source 060555f25856acf3a21b6f0733771bf4fb2c5168, ir 50dcf4c5b0d742830d059b887e0928cc55c8d6ff. One separately authorized causal complete-closure retry added those exact blobs, without changing any source; complete manifest SHA93f17621abb7e6555144ba653c4eb93464d62ac3122812a2ae8c6e81898ed14a, all literal relative Zig imports resolved. Raw incomplete manifest SHA cb78ce1e04c2a3ea00a9e838d1b9ae2e3f4df160fef89cef599d1a237ac84bc5 preserved. No additional retries.

Reproduction from a clean writable exact source checkout, under ordinary unprivileged Linux x86-64. Use the pinned `./zig` launcher (or byte-verified cached compiler), fresh output/caches, admission of both ELF products, and exact denominator/names as in the JSON:

```sh
./zig test -target x86_64-linux-musl -O ReleaseSafe -lc -static \
  --dep sys -Mroot=apps/zxsh/src/test_netlink_adapter.zig -Msys=libs/sys/src/root.zig \
  --test-filter 'recorded carrier' --test-filter 'recorded adapter' \
  --test-no-exec -femit-bin="$out/adapter" \
  --cache-dir "$out/cache" --global-cache-dir "$out/global-cache"
./zig test -target x86_64-linux-musl -O ReleaseSafe -lc -static \
  --dep sys -Mroot=apps/zxsh/src/test_netlink_fake.zig -Msys=libs/sys/src/root.zig \
  --test-filter 'recorded ' --test-no-exec -femit-bin="$out/pure" \
  --cache-dir "$out/cache" --global-cache-dir "$out/global-cache"
readelf -h -l -d "$out/adapter"
readelf -h -l -d "$out/pure"
"$out/adapter"
"$out/pure"
```

**Boundary:** these standalone roots exercise only recorded in-memory replay, local harmless CLOEXEC memory-file carriers, regular fixture snapshots, allocation failures and ownership/reuse controls. There was no app graph, no evaluator runtime test, no live transport test invocation and no live-syscall instrumentation in this unit proof. The next distinct qualification is the independently reviewed graph/product and exact original 30 recorded IDs under live-transport refusal observation; the 2 intentionally real-path original IDs and separate procfs path remain held. No unsupported-ID gain, reference/ratchet change, canonical merge, CI activation or shared count graph integration follows from this receipt.
