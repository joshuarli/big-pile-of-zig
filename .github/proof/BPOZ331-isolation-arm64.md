# BPOZ-331 ARM64 native alternative: inert source-only design

Do not activate until the coordinator has reviewed the exact production
candidate and runner capacity. No caller switch, no ARM64 native inventory
qualification, no canonical pin/release action. The existing x86 result
was obtained with the exact a0989 experimental candidate; this design uses
the newer exact post-218 candidate `8dbf435a7395f410bd80535aa3b8144b60ff22da`,
tree `6cbf2fb53e5944a5047bc7dd11f5e8c81dfe6887`. If that source changes before
activation, reconcile explicitly and requalify the actual source, not a stale
artifact. The current x86 exact product qualification remains independent.

## Existing native ARM64 environment

The #217 default workflow run52236084756 native ARM64 isolation job161534670275
actually built the original qualification image and passed the unchanged
Python socketpair and native Zig isolation profile. It saved the actual key
`linux-qualification-image-arm64-45e0108b86cb868fb4246bb7d4254ca48715b3a4978bc972c2aec7b2c4a905cf`.
The distinct native ARM64 M3 job161534670356 restored that key, loaded the
same image ID `sha256:c3b805353f3a40d00590ae63c377cbc5f8c496361152efd5f93e8429fd4b9255`,
and actually passed the original probe. The exact post-218 candidate has
identical blobs for the qualification image recipe, Python probe, namespace
shim, Zig consumer, container entry, gate, load helper and verify wrapper.
Require this actual cached image ID and native architecture; unavailable
cache or namespace support is a refusal, not a green alternative or a
justification to broaden privileges.

## Build and witness

* Native `ubuntu-26.04-arm` with `uname Linux:aarch64`; reject emulation.
  Execute the bundled native Zig 0.17.1 graph build with
  `-Dtarget=aarch64-linux-musl -Doptimize=ReleaseSafe -Dzxsh-native-tests=true`
  and exact source revision in a separate clean checkout, preserving
  original gate source read-only. No alternate compiler environment.
* Build exact Rust source b293 (tree0bc50ffddcef2dda4f770373a394a0fd36e72438)
  in its own locked OCI test image on native arm64, with original verification
  profile and target `aarch64-unknown-linux-musl`. Verify source checkout,
  Dockerfile, Cargo.lock, native compiler host, compiler commit, pinned OCI
  index and actual image ARM64 identity. This is not reuse of the x86
  source-native reference archive, nor creation of an ARM outcome inventory.
* Preserve all six actual executable bytes and hashes, native ELF
  AArch64/no PT_INTERP/no DT_NEEDED, musl startup symbol checks on both
  interpreter/test-runner pairs, exact candidate version and actual
  build/runner receipts before witness. Verify hashes in the same runner
  before and after the isolated execution.
* Execute the same previously accepted disposable qualification envelope
  (native ARM64 existing cache, outer network none for containment only,
  CAP_SYS_ADMIN and NET_ADMIN and existing unconfined profiles). No
  additional host mutation/privilege. The source and candidate binaries are
  read-only mounts and output is private.
* The original unchanged Python probe and original native Zig consumer must
  first actually pass. The two outer guarded refusal controls run before
  any opt-in. The existing shim creates the nested namespace; unchanged
  inner witness requires independent net and mount namespace changes,
  only loopback, empty routes and inaccessible private marker. Run original
  Python socketpair positive, independent Python named abstract stream
  exact-byte positive, then the exact XSH probe under both source products.
  Require exact output/status, zero stderr, the actual inner completion
  marker, and restored outer marker/namespace. This tests the explicitly
  accepted stronger named stream alternative, not being able to replace
  a socketpair with an unrelated operation or claiming generic socketpair
  equivalence. An unavailable named stream is not success.

Proof scripts/workflow are isolated from the candidate source. This is
source-only staging (Bash/POSIX shell syntax and YAML parse checked), no
native ARM build or test is claimed. Activate `proof/bpoz331-isolation-arm64`
only after coordinator review and actual capacity. Cache missing or image
wrong must stop without fallback or rebuild.
