# Native platform follow-ups: isolated qualification recipe

Status 2026-12-28. This is an operator-reviewed recipe, not a new workflow,
permission change, qualification result or request to modify a host. Do not
run a privileged test against the workstation or shared production root.
Use a disposable native Linux x86-64 runner, not emulation.

## Existing fixture envelope and what it proves

The current BPOZ `scripts/verify-linux-container.sh qualify` (at 7abd9d1b)
already starts a throwaway container with `seccomp=unconfined`,
`apparmor=unconfined`, `CAP_SYS_ADMIN` and `CAP_NET_ADMIN`, its own normal
container PID/mount/network namespaces, a read-only source mount and a
writable output mount. These are existing **fixture-only** settings, not a
license to add capabilities to the standard proof or alter a host's
security policy. Its qualification image is built from pinned inputs in
`tests/peers/ssh/Dockerfile.openssh` (qualification target), but that file
does not explicitly install bubblewrap.

The default b2930301 proof uses the XSH source test image
`oci.17166969.xyz/xsh/test@sha256:b95d844cc19c1534c80a0ee1908537fca29b9f972cf1dce8d36491669491d80f`.
It has the reference's fixture tools and non-root compat user (uid 1000).
The default run has AppArmor unconfined but **not** the separate qualification
container's seccomp setting or added capabilities. Its observed candidate
reference receipt reports BPOZ-328 unmeasured. The attached ordinary-user
cloud demonstrated user-only bubblewrap success but full unshare-all
NETLINK_ROUTE denial. Do not assert that the existing qualification image
or capability envelope resolves the witness until the exact preflight and
both actual tests pass.

Use the same pinned XSH image for the independent exact b2930301 product
witnesses below, after the coordinator authorizes a disposable fixture in the
existing qualification envelope. Verify the pulled image digest, actual
kernel/architecture, required tools and raw fixture/product receipts. Keep
the default reference proof image/flags and its original failed result
unchanged. Do not disable host security settings, use host PID/network
namespaces, bind a Docker socket, mount host devices or use `--privileged`.

## Prerequisites and product identity

- BPOZ-317 sparse fixture: branch `campaign/bpoz-317-sparse-copy`,
  44ca5aac. It requires **foundation XSH 88c37ad65c5261e6b0ca11ace62347496119a425**,
  not b2930301. Native source-built products and exact Zig launcher, same
  scratch mount. No expected.zon yet.
- BPOZ-325 real mount/device witness: branch
  `campaign/bpoz-325-real-platform`, c868d64c.
- BPOZ-328 sandbox witness: branch `dot/bpoz-328-userns`, 96656e0a.
- BPOZ-320 delegated CPU cgroup witness: branch
  `campaign/bpoz-320-cgroup-cpu`, 24c636b6.

The staged BPOZ-325/320 drivers read the pin from their checkout and
authenticate the committed source-reference receipt and actual selection
receipt/product hash. Do not run a b2930301 product against the 6aa5a740
canonical pin. Select either (a) actual authenticated 6aa5a740 source
reference plus qualifying current-baseline ZXSH or (b) an explicitly
isolated experimental checkout carrying the b2930301 selection and the
staged driver, with exact source-built b2930301 reference artifacts and
the revised proof's actual b2930301 candidate/selection receipt. Path
changes in the archived triplet are allowed only after digest verification;
the candidate receipt must name its actual clean source. No release binary,
handwritten receipt, or guessed pass.

For b2930301, original reference archives 17962940897 and 17962114493
(run 52070968462) are independently authenticated; use the exact
verification product trio. The original candidate-second artifact
18022725654 contains digests and reports, not binaries. The revised
reporting proof preserves the actual candidate trio and selection receipt.
Wait for those products or an independently qualified canonical-baseline
triplet; do not launch a separate speculative build to manufacture evidence.

## Disposable runner command shape

For the existing isolated qualification cap envelope, use the pinned image,
read-only mounts of the verified checkout/product/receipt inputs and a
unique output directory. The operator selects actual absolute paths with
safe ownership. Typical command shape:

```sh
image='oci.17166969.xyz/xsh/test@sha256:b95d844cc19c1534c80a0ee1908537fca29b9f972cf1dce8d36491669491d80f'
docker run --rm --platform linux/amd64 --network none \
  --security-opt seccomp=unconfined --security-opt apparmor=unconfined \
  --cap-add=SYS_ADMIN --cap-add=NET_ADMIN \
  --mount "type=bind,source=$VERIFIED_GATE_CHECKOUT,target=/gates,readonly" \
  --mount "type=bind,source=$VERIFIED_PRODUCTS,target=/products,readonly" \
  --mount "type=bind,source=$UNIQUE_OUTPUT,target=/out" \
  "$image" <approved-fixture-command>
```

The placeholder is an operator-selected command from the narrow cases
below, not an instruction to run arbitrary privileged code. Record
`docker image inspect` identity and each actual command/status.
There is no host-wide mount, device, userns or cgroup configuration step.

### BPOZ-325: mount/device

In the disposable container's existing cap envelope, create a distinct
private **child mount namespace** using the already installed `unshare`
utility with the mount option and private propagation. The staged driver
itself refuses the PID 1 namespace, shared/slave mount propagation, missing
existing caps and ambiguous mounts. Supply the child's actual
`readlink /proc/self/ns/mnt` identity to `--authorized-namespace` and
a unique private scratch directory. Run the exact staged documented
`scripts/zxsh-platform-qualify.py` command with verified products and
receipts. Its independently observed tmpfs, child mount-namespace and
optional nodev char-device metadata witnesses are bounded. No host
mount, block device, loop device, partition, swap or kernel settings.
A remaining denied or unmeasured fixture must stay open.

### BPOZ-328: ordinary user exact sandbox

Use the same disposable envelope but run only as the ordinary compat
uid/gid (1000:1000), with `HOME=/home/compat`. Mount exact pinned XSH
source/verification products read-only and supply a writable isolated
scratch/output. From the staged gate checkout:

```sh
sh /gates/scripts/zxsh-userns-preflight.sh
```

Only rc0 admits the full namespace/mount shape. Verify `bwrap --version`,
and run the unchanged exact `test_real_sandbox_preserves_read_only_sources_and_hides_home`
with verified Rust xsht and ZXSH zxsht in the pinned XSH checkout; retain
unique event streams, stdout/stderr and statuses. Both must execute and
pass. Exit 77 or skip is not qualification; do not relax host or fixture
policy further to force a success. Retain the old inventory unchanged.

### BPOZ-317: same-mount sparse-copy

Does not need added capabilities. Work on a private native Linux x86-64
musl scratch mount with actual SEEK_DATA/SEEK_HOLE extent support and
foundation source artifacts, stage the exact branch, record with
`scripts/xsh-oracle.sh record`, replay `check`, and execute rootfs unit
tests according to the branch's README. Require real source gap, transfer
counter, destination gap, content/size and unchanged old macOS receipt;
record real mount identity. The current b2930301 end-to-end sparse test
is not this separate foundation observation.

### BPOZ-320: explicit prior cgroup delegation (operator required)

The above Docker capability envelope does **not** imply cgroup v2 CPU
delegation, a writable private subtree, or uncapped CPU headroom. Do not
bind a writable host cgroup root or change the shared parent/controllers.
An operator must supply an already delegated private non-root parent with
cpu enabled and no processes. Run only the staged BPOZ-320 gate inside the
provided native environment. It creates/cleans its own child hierarchy,
requires independent kernel quota/throttling observations and compares
both authenticated runtimes. If unavailable, leave the ticket open.

All gate statuses remain explicit. These narrow witnesses do not close
broader platform qualification, reference promotion or native release
approval on their own.
