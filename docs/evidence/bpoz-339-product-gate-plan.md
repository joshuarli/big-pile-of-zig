# BPOZ-339 focused native product admission (inert review plan)

Status: source and driver staged only. No workflow, release, production pin, ticket transition, or native successor qualification. The source under review is 43994234d0dcf0a976a4cbea4c4d09d130c0dc1a / tree b1ed02c296f9318ead850b606be3a84632af5013. Rebind this plan to the final integrated source without modifying its fixed reference inputs. Preserve BPOZ-342 release hold independently.

## One product graph

Use an authorized native AMD64 Linux host, pinned Zig 0.17.1 via the repository launcher, and an exact clean checkout of the reviewed combined commit. Record the commit/tree, compiler/archive SHA, producer job, actual target, optimization, native-tests flag, CPU floor and all three product SHA256s. Do not reuse a stale compiler install or a mutable worktree. The unit and product graph can be built together, on one native host:

```sh
./zig build --build-file apps/zxsh/build.zig -Dtarget=x86_64-linux-musl \
  -Doptimize=ReleaseSafe -Dnative-tests=false -Dsource-revision="$revision" \
  -Dtest-filter='root-bound source refuses external and replaced roots before consuming bytes' \
  -j1 --summary all --prefix "$product_prefix" install test-focused
```

The app's install/loader-unit steps share the selected root modules and product artifact paths. Native fixtures are not needed by the private regular-file loader unit; do not silently change native-tests=false to true or substitute that build for the shipping products. Require the named targeted loader test actually executes, with a passing result, not a skip, not just successful compiler semantic checking. Preserve raw build/runner logs; inspect the focused test count and named output including its module loading sentinel. If another reviewed lane already builds the exact shipping product, extend its build graph with the focused unit or use the emitted product directly rather than compiling a duplicate product graph. Merge scheduling may put several focused tests in one test artifact after reviewing the exact combined build; do not silently replace one focused control with an unrelated passing test.

Independently run the very small rootfs confinement source unit group (not another ZXSH graph):

```sh
./zig test libs/rootfs/src/confine.zig -target x86_64-linux-musl -lc -O ReleaseSafe
```

Require all three original/current tests actually executed with no skips: validate path escapes, Linux openat2 flags, and the new `regular confined reopen uses a pinned inode after pathname replacement`. The loader unit tests a private contained symlink, external symlink refusal and a moved/replaced root descriptor; the rootfs unit uses only private regular files/symlinks plus synthetic special-file mode metadata. Do not create or open real devices, run privileged experiments, mutate ambient roots or broaden syscall access. A missing authenticated procfs or non-Linux/32-bit environment is unsupported and a hold, not a passing skip. All existing rootfs read/stat/write APIs remain untouched semantically: the shared openLinuxFlags helper preserves existing intent flags, confinement flags and EAGAIN retry. Run the existing native test-unit-rootfs gate using its ordinary recipe as part of integrated CI, retaining its original cases and results (no new hardware requirement).

## Rebindable focused product replay

Run the actual source revision product binaries after verifying the producer's checksums, static-musl linkage and provenance. The driver rechecks 64-bit x86-64 ELF with no interpreter/needed entries, the actual host, executable/source pairing, frozen Rust products and input digests; an ELF inspection alone is not provenance. Extract both Rust reference products via their existing admitted receipts:
- b29303014216eda9e3ec3625f37d1b89d9003c34 reference interpreter SHA f9686660f7979bb1007248a260c663f24ce8d44f6965281bf6f90ced1f7737bc (original verification product);
- current Rust 1e120b4f4ded33c6279bcdfa881cb00241e5298c release xsh SHA d1f1127e573f18a03a74adcb113183d681f888260be65e16df3b9751e38e9b65, xsht SHA 35bcf804651ef11dc349eb30c8fa6714114c7055e80d8184e0312b8e3ed43231 (both static published products). The b293 pin remains canonical and is not advanced.

Use absolute input paths and a fresh untracked-outside-checkout private evidence directory, on the checkout whose HEAD is the product revision. The invocation inputs must originate from one exact producer manifest, not fresh arbitrary hashes selected to admit stale artifacts. Example (variables are assigned from the reviewed producer manifest, not this document):

```sh
"$b293_xsh" scripts/proof/bpoz339-product-replay.xsh -- \
  "$product_prefix/bin" "$b293_xsh" "$current_rust_pair" \
  docs/evidence/bpoz-339-product-inputs.json \
  tests/gates/zxsh-module-graph/module-graph.xsh \
  apps/zxsh/parity/cases/bpoz339/equality-context/exact-shape-test.xsh \
  "$new_evidence_directory" "$revision" \
  "$zxsh_sha256" "$zxsht_sha256" "$helper_sha256"
```

The driver uses the exact frozen 21 single-script fixtures and original b293/current Rust raw expectation fields, preserving bytes in independent per-arm logs and comparing only the normalized private fixture path. All 12 unexpected-type refusal controls must refuse with the original exit code and no stdout. The 7 right-context successes and 2 intentionally unresolved left/both-fresh successes remain distinct; no new scoring or inferred expectation. Require all 21 exact or retain a hold with full actual outcomes. The unchanged current graph nine tests (original blob 5f5d45c39507ed0e223c0321f1ef7fd92d6f378e) and exact reduced native one (blob 6e7f139335630dd1212ffa112362602fd1ac2e91) each require exact identity, actual terminal events, no skipped or missing test, successful complete run. The candidate graph may reject `a_link_out_of_the_root_is_refused` because it must fail closed before reading the externally linked entry and cannot discover that file's imported member. Retain raw difference and failed original result, never fabricate the diagnostic, read external bytes, modify the upstream fixture, or treat this result as nine of nine by policy exception. Report any missing/surplus event or malformed receipt as held. The script has no CI trigger and no candidate execution has been performed at staging.

## Reuse protected and consumer gates against this same product

Existing 25 graph direct controls: use the exact historical driver .github/proof/zxsh-module-graph.py blob 90d4a797219cce3012517f0081fdff77dcc20806 at 5d443fff2f544a7ab5c5959faa4791011fe7dff3 and source-bound oracle docs/evidence/bpoz-339-current-module-graph-oracle.json at 93ada9b73f8b5cbdffcd1d9aa7bafd212df253fc. Do not introduce a fresh Python implementation or duplicate the product build. Replay the existing 23 direct controls + the two current Buildlib graphs with the same actual Rust current runner and candidate native runner, clean Buildlib 03db65ffba87e79d87d8baa8cd0d95d4f1dc4bbc (tree 5bdaa0fc49507c825e2fd1e22f2683c1d5987595), preserving raw report. Its historical strict three outside-root policy controls check early canonical containment, not byte-exact Rust diagnostic parity; this is a separate gate and cannot waive the graph-nine failure. The prior receipt is dad7d68e667a24c0a4095307737494ab1fe0eaf2 / docs/evidence/bpoz-339-module-graph-acf28782.json, run 52556397797, artifact 18160837752 SHA c6e514c341538f0164d1f1854c60c52c9380dcbda6edb2b580c828d42d13b912.

Re-use the same previous applet controls (12 Rust, 14 Zig), 28 original protected lint IDs, 12 actual nested Buildlib cases, and W9/core module-cache direct/protected witnesses from exact core8a535ee5 (do not replace or filter them). Rebind exact fixed fixture identities and all compiler/cache cold/warm/mirrored-import checks; preserve d507 canonical import alias identity, embedded-module/shadow rejection, physical mirror and committed manifest, with a byte-provenance audit. The old core receipts are not proof for a combined source. Independently revalidate current pinned Buildlib 588/588 and 10/10 commands, unchanged comparator and all 16 prior GONE-only rows via immutable source and receipts; do not reinterpret its original nonzero status as a pass or edit its exception inventory here. Repomod 1,396/1,396 must be freshly run on the same product under its existing native gate. Where the established consumers require the release archive contract, pack/admit the already-built exact product through the existing reviewed archive gate (or attach its output from the common producer); do not create a second hidden compiler build or publish a release. Keep native verification-mode inventory qualification distinct from shipping-product results. Record any unresolved/unavailable consumer or baseline pins as an explicit hold.

Use receipt digests and source-bound records, not repeated broad qualification while an exact focused failure remains open. Do not run full native matrices or publish an experimental release merely because implementation advances. On the combined candidate, gate the exact resulting source and all concurrent lanes' independently retained acceptance rows; the module driver is additive evidence only.
