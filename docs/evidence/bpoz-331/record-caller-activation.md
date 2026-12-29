# BPOZ-331 record-caller activation candidate

The exact independent [native shadow and caller proof](exact-shadow.md)
covers the three default host-side record invocations: one per shard and
both aggregate architectures. This candidate changes those three CI
calls only. They execute the locked published b293 Linux-musl XSH
through a narrow Buildlib bootstrap, with no PATH interpreter selection
or Python fallback. The diagnostic native Zig XSH remains a shadow
product, not the selected production bootstrap.

The source for the Buildlib bootstrap is pinned at
c15befa75a744f5b6f6e3b48de2b0691a8894096, Git blob
aabac0a4fb9e00a86b71a7f1f142a0286e6cfbf4, 12550 bytes,
SHA-256 414f5b44ba6c546fa7b5490f00bda1b2198b6ea308f6e2005bf01531ba4fd3ad.
The launcher verifies the exact bootstrap (including optional offline
preseed), delegates target selection, lock parsing and private atomic
runtime acquisition to Buildlib, and execs only the verified runtime.
The consumer lock selects the previously qualified b293 release, not
the current PATH.

Independent local launcher checks used exact Buildlib source and native
AMD64 pinned executable 4c98d578490d755316c8922bc7d582004b96dd26af490d204b3b36361b0b016f.
Cold preseed and warm cache returned status 0 for a valid producer-shaped
single record; revision mismatch, missing aggregate and tampered
bootstrap each returned 1. Shell syntax passed. The existing full
93/49/57 controls and 23 actual caller replays are separately bound to
the original proof, not repeated. Since that proof, one registry row
was added for rootfs; all 22 distinct required behavior modules are
unchanged. The aggregate still reads the current registry and requires
the actual receipts. Normal CI on this exact combined caller tree is
still required before merge. No manual matrix was triggered.

The old Python record scripts and their tests stay as frozen regression
oracles, not fallback callers. Image save/load, isolation and capability
callers are deliberately **not** activated here. Their source candidates
and exact dual-native evidence are retained. The isolation probe uses
an explicitly guarded named AF_UNIX stream rather than socketpair.

The Dockerfile pins an immutable base OCI digest and owned-tools OCI
digest and validates individually checksum-locked signed APKs in an
offline exact package inventory installation. This establishes the inputs,
not a permanent final config ID for freshly built timestamp-dependent
images or the identity of the arbitrary cached tag. In particular the
legacy capability report is `musl` / `1`, while the installed package
was `musl-1.2.6-r2`; the latter cannot substitute for the former.
Before activating capability reporting, bind the actual target CPython
executable to its immutable owned-tools donor and verify the installed
package closure or equivalent source-bound rootfs manifest. Do not
hardcode historical image IDs or infer the host libc from the static
XSH executable. The ordinary cold-cache, generic verify and Linux
qualify routes remain unchanged in the meantime.
