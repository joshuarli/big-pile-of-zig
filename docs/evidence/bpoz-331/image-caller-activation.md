# BPOZ-331 remaining image and container callers

This candidate activates the already-qualified XSH image cache and exact
isolated named-stream probe, and retains the legacy capability values only
after admitting the actual qualification environment. It does not use a
historical Docker image ID as a new input lock.

The exact prior native image-build proof [run 52233025324](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52233025324)
retained both actual qualification package databases. Its two raw artifact
archives were downloaded and checked byte-for-byte again (full SHA-256 and
all 27 member CRCs each). Independently verifying the immutable base OCI
index, platform manifests, and complete compressed layers yielded exactly
the same 29-package base database bytes. The previous native signed,
checksum-locked APK installation added 41 packages without removing or
substituting a base package. Normalize the 70 unique records by package
name, taking P/V/A/C (name, version, architecture, checksum) separated by
TAB and terminated by LF. Each architecture has its own actual expected
digest and therefore detects missing, extra, substituted or cross-target
package identity.

The immutable owned-tools OCI index and both platform manifests and complete
compressed layers were also verified independently. They establish the
CPython interpreter ELF, libpython and platform.py file hashes; the base
layer establishes the musl loader hash. All four selected native files must
be regular files with their exact digests. This does not attest every bit
of the final generated image, but it identifies the actual native libc
and exact legacy capability donor without treating a new OCI config
timestamp as a semantic change. The donor's platform.py scans the
interpreter ELF on musl, and the existing independently qualified native
comparison established the legacy `musl` / `1` marker on both architectures.
The installed real package remains musl-1.2.6-r2. No capability value is
inferred from the static XSH runtime. See [structured receipt](image-identity.json)
for the independently verified manifests, target layer hashes, actual
package rows and donor identities.

The existing Buildlib consumer `qualification.xsh-runtime.lock` remains
the authority for the native XSH inputs. The Docker scratch-stage ADD
lines are asserted to be exactly its URL and SHA-256 on each architecture
before the existing qualification image selection/build; the image cache
key includes the lock. The embedded runtime is copied mode 0555 and its
actual byte size, SHA-256, target ELF64 header and startup are checked
before executing the identity admission. The normal container interface
therefore works cross-host without trying to execute the Linux binary
on macOS. The generic verify execution and original outer container
privilege flags and inner isolation profile remain unchanged. No network
acquisition occurs inside isolation.

The original outer marker and refusal, independent fresh/relocated
workspaces, Zig consumer and success-line checks remain. Load/save are
the exact previously qualified XSH host-side helpers through Buildlib.
On the admitted container route, every selected failure is terminal; no
PATH interpreter or Python fallback. Direct `gate-linux.sh` without the
container selection remains an explicitly distinct legacy host oracle
route for arbitrary local Linux environments. It is not selected after
an XSH failure. TLS, drift and independent comparison tests still own
their existing Python fixtures.

Local b293 AMD64 check/lint/fmt and exact archived package digests passed.
Permutation of all records and fields preserves the digest; mutation and
cross-arch data change it; duplicate/missing package and malformed identity
fields fail closed; a nonadmitted direct host fails admission. Exact
recipe and actual native b293 ELF/bootstrap pass; four changed recipe/lock
and four wrong size/hash/type/ELF cases refuse. All changed shell scripts
pass syntax check. This is local evidence, not fresh native image proof.

## Fresh native activation gate (pending root review)

Only two bounded native jobs, one per AMD64 and ARM64, on the ordinary
disposable runner envelope. No full qualification matrix or synthetic
validator rerun. Require the exact clean candidate checkout and actual
native host architecture.

1. Require a unique absent qualification image tag and build through the
   original qualify caller on a clean runner. Record actual recipe,
   lock/source and target identity, image config/rootfs, and complete
   output. Do not use prior image adds or a fixed historical config ID.
2. Run the actual normal cold qualifier with only `isolation`. Require
   exact runtime/identity admission before the original probe, original
   outer-hidden/sentinel conditions, both fresh/relocated Zig and XSH
   network/isolation success lines, and the structured native profile
   receipt (one pass, zero unavailable/emulated). No sandbox privilege
   expansion or network outside the existing envelope is introduced.
3. Execute the actual XSH cache save, remove only that disposable tag,
   then execute XSH cache load. Verify loaded config/rootfs equals the
   cold image. In an ordinary nonprivileged read-only-input container
   verify same actual runtime and package/donor identity and compare
   the XSH capability report against the independent legacy oracle in
   the same work directory. Preserve raw dynamic filesystem statistics;
   stable ABI/kernel/libc marker and fragment size must match. No repeat
   compiler or full test matrix is needed for this identical warm image.
4. Preserve exact source/run, actual output, raw identities, sizes/hashes,
   elapsed phases and failure statuses in artifacts. An unavailable
   upstream input or runner restriction is a blocker, never a fallback
   to an older image or waived acceptance. Ordinary CI remains required
   before production integration.

No hosted job was launched to establish this candidate.
