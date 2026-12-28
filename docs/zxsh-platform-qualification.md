# Real Linux platform qualification (BPOZ-325)

This opt-in gate adds a narrow **real** platform witness beside the existing
bpoz300 emulated and unprivileged cases. It does not claim full Linux device
coverage.

An operator must provide a native Linux x86-64 environment with an already
authorized, isolated private mount namespace, existing required capabilities,
and a private scratch directory. The gate refuses the PID 1 mount namespace,
shared/slave/ambiguous mount propagation, missing capabilities, and missing
independent utilities. It never acquires capabilities, creates a user
namespace, maps UID/GID, or changes the caller's mount propagation.

```sh
python3 -I scripts/zxsh-platform-qualify.py \
  --authorized-namespace "$AUTHORIZED_MOUNT_NAMESPACE" \
  --scratch "$PRIVATE_SCRATCH" \
  --reference "$XSH" --reference-receipt "$REFERENCE_JSON" \
  --candidate "$ZXSH" --candidate-receipt "$SELECTION_JSON"
```

Use the committed canonical source-reference receipt with its exact Rust
verification product, and an already qualifying Linux selection receipt
with its exact ZXSH build product. The gate verifies both identities before
running. Execute on the matching current reference tree.

The gate tests independent kernel controls before measuring:

- A disposable small tmpfs at its own freshly allocated path, with nodev,
  nosuid and noexec. Each runtime mounts it, reads a marker, and unmounts;
  the independent observer verifies mountinfo, flags and removal.
- A child with a genuinely distinct mount namespace. The independent
  control and each runtime report its kernel namespace inode; the parent's
  namespace does not change. No user namespace or privilege mapping.
- If allowed by existing policy, a disposable character node with null-device
  metadata inside the nodev tmpfs. The independent observer verifies type and
  major/minor numbers. The gate never opens the node.

It modifies only its newly allocated scratch path and never performs block
device, loop, partition, swap, system clock, reboot, module, sysctl or
host-wide mount operations. Cleanup removes only that exact observed private
tmpfs; unexpected mounts or leftover files fail rather than being recursively
deleted. Keep BPOZ-325 open for remaining independently authorized platform
coverage.

Keep raw stdout/stderr and status per runtime, product and fixture identity,
and the explicit partial-coverage lines. Exit 77 means needs_environment.
A runtime failure after a positive control is a failure, not a skip.

The attached cloud Linux host has no effective or bounding capabilities
(CapEff/CapBnd zero, NoNewPrivs=1) and no exposed loop device. It correctly
refuses actual operations. Five mountinfo parser/classifier controls pass;
no real native coverage is claimed by this staging branch.
