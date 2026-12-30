# Zig 0.18 package API discovery-only proof

This is an experimental source qualification, not a production pin change.
Source `ba4ddb5f02884d35f35d7cf3ce1c09923f7efce8` is the exact five-file successor of the
previous encoding precedence correction `754b4ca2af2cda8dbcdab51804a6cce9082c151a`.
The original provider source/tree and both encoding postimages remain exact.

Predecessor hosted discovery 52679447511 (artifact 18210618989, SHA-256
142231c7dba284332a8fa38345ee3cd6c0e22a04218d95ea047a7cf4860dfc3e,
61 CRC-checked members) preserved all 56 stable package IDs, both official
development donor seeds and prior provider evidence, but failed closed with six
development configurer diagnostics. The complete original ZIP and member inventory
are durably recorded at `71521eb603f0d46b57851dfbd90bb4eca29723d6`.
No development package inventory or package-suite score was admitted.

## Coherent source correction

- Qualification receipt graph maps become unmanaged with explicit original arena
  allocator; the exact top-level step table is selected from stable Build or the
  new Build.Package. Run identity, duplicate lane rejection, undiscarded run
  dependencies, side-effects and serialization are unchanged.
- Fastmem retains its assertion against the exact public module table. Uring's
  root-package-only bench gate and UTF's dispatch namespace hash use the exact
  original package hash, now relocated to Build.Package on the development compiler.
- The new CPU baseline API requires ABI and returns an optional model; the
  stable call is retained, and the name-based fallback is unchanged. Both pinned
  Linux x86_64 musl baselines are `x86_64`. Upstream independently changes the
  macOS x86_64 baseline from core2 to nehalem; this proof gives no macOS claim.
- The directory walker cleanup passes the already available Io only for the
  development API; stable cleanup remains unchanged.

Both exact pinned formatters parsed all five source files. The exact local
patched Git blob hashes match the staged source and `git diff --check` passed.
Full local Git checkout had 20,665 tracked entries, no omissions. A source archive
that omitted 1,161 TLS documentation/fixture paths via Git export-ignore was
rejected for the actual source control. The development package directory was
materialized from the two exact official archive hashes and all 102 Aro plus
16 translator files matched the previous hosted native package manifest.

Actual local full `build --help` commands on stable and development both
terminated with SIGKILL/exit 137 and empty stdout/stderr; no inventory or
compiler diagnostic. A tiny qualification receipt graph on stable original,
stable candidate, and dev candidate likewise terminated 137 with no receipt.
The cause is unclassified: no claim that OOM, host restrictions, or the source
caused it. No full local rerun was attempted.

Independent direct native compiler tests are a narrower positive control.
Source `api-control.zig` (SHA-256 9ef3a0fbcb4cd60de48c136b5c80e275bf8531a3f0e3f0619f43e48dbb8f024d)
executed three tests per exact pinned compiler, all 3/3 passed with exit 0 and
identical raw logs. These exercise map insertion/revisit/duplicate behavior,
package hash and table field projections, Linux x86 model identity and cleanup
function type shape. They are not real graph tests. Initial fixture only used
the wrong reflection field `params` (both compilers rejected it); changing this
to their actual `param_types` fixed the fixture. No candidate source change was
needed. Local raw exit/stream digests and corrected output are in
`local-diagnostic.json`.

## Hosted proof

Inert until the exact commit is explicitly reviewed and its one distinct
`proof/zig18-configurer-package-api-discovery` activation ref is created. The
workflow checks the five exact source preimages/postimages, both unchanged
encoding postimages, precise two-parent source ancestry and clean candidate.
It authenticates the original provider archive (artifact 18208889680) holding
native and cross fixture/export results, and the immediately preceding
unsuccessful discovery archive (artifact 18210618989). Both authentication
steps are fail-closed; the latter was run locally against the actual ZIP.
The stable denominator is the same exact 56 unique sorted IDs with SHA-256
e27cd32eb97b4a5bcc689f587b8ceca212a8390ea0c736d014b0ed3a4b450bca.

The hosted execution reuses prior provider results without rebuilding fixtures,
acquires exactly pinned development compiler and donor archive bytes, seeds
one explicit development package root through native `fetch --save-exact`,
and attempts stable and development package discovery in the pinned native
AMD64 OCI image, nonroot/cap-free/no network at execution. Both inventories
must be exactly identical to all 56 prior stable IDs. The helper exit code
alone is insufficient: unavailable configuration heading, empty or duplicate
inventory or mismatched IDs are hard failures. Raw stdout/stderr and status are
retained. No package tests, benchmark, cross execution, or new production pin.

A green proof establishes only discovery. Actual ten translation callsite
package gates and normal qualification remain separate. A new compiler error
or environment failure is HOLD, not an authorization to rerun or weaken a gate.
