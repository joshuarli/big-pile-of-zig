# BPOZ-328: qualify the retained sandbox witness

The historical Linux Rust reference contains one failed test:
`formal/tests/scripts/test-check-fresh.xsh::test_real_sandbox_preserves_read_only_sources_and_hides_home`.
Keep this recorded outcome intact; do not rewrite the inventory, skip the test,
or interpret its historical failure as a passing native witness.

The test requires more than creating a user namespace. It invokes bubblewrap
with `--unshare-all`, read-only source bindings, masked home/root, private
`/tmp` and `/run/user`, a private `/dev` and `/proc`, cleared environment,
and child-lifetime enforcement. It asserts source contents, read-only source,
masked home sentinel, and exact Lean thread/stack environment.

Run `sh scripts/zxsh-userns-preflight.sh` as an ordinary user on an already
authorized native Linux x86-64 host. Exit 0 admits the namespace shape only;
exit 77 is **needs_environment**, not a test pass; any other result refuses
qualification. The preflight never relaxes host security settings or obtains
privileges.

On December 28 the ordinary-user cloud probe with bubblewrap 0.12.0 and no
effective/bounding capabilities (NoNewPrivs=1) admitted a user-only namespace,
but the complete namespace/mount shape refused with
`bwrap: loopback: Failed to create NETLINK_ROUTE socket: Operation not permitted`
and exited 77. Thus a user-namespace-only probe is insufficient. The fresh
reference-refresh run 52219971823, candidate-second 161483351948, likewise
records the exact test as `needs_environment` (pinned Rust b2930301 failed).
The candidate's full native receipt lost zero of 17,774 protected outcomes;
this capability remained the sole unmeasured case.

## Actual measurement on a capable native host

Use the existing pinned verification products, not a released Rust product
without native fixtures. Start from a clean BPOZ checkout and a complete local
XSH repository (export `XSH_REPO` if not in the usual checkout location).
Use the currently canonical reference selection:

```sh
python3 -I scripts/zxsh-inventory.py --restore-linux-reference
# The restore helper prints the validated verification products directory.
# Use its exact checkout + product directory; don't guess or substitute them.
```

If separately qualifying the frozen b2930301 candidate proof before pin
promotion, use independently authenticated source-built reference artifacts and
exact matching XSH source checkout as in the #198 proof, not the release-helper
command against a different canonical pin. Run the exact test under verified
Rust `xsht` and the matching native-feature ZXSH `zxsht`, each from the
pinned reference checkout, in a writable scratch directory. For each runner:

```sh
file=formal/tests/scripts/test-check-fresh.xsh
id="$file::test_real_sandbox_preserves_read_only_sources_and_hides_home"
# Set runner to the verified absolute product path and events to a unique absolute path.
"$runner" test --events-jsonl "$events" --exact-id "$id" "$file"
```

Require both independent runs to execute this exact case and pass, never merely
report a skip. Preserve event logs, stdout/stderr, exit codes, host identity,
bubblewrap version, product digests, XSH source commit, BPOZ source commit and the
unchanged historical receipt. If the preflight admits the environment but one
test fails, investigate a genuine difference. Do not change the historical
inventory or claim the witness closed until both actual test results pass.
