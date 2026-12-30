# Zig 0.18 section fields discovery-only proof

Experiment source `2383eb07c55aec5ca6147e9af610e09a091b951f`, tree
`bedba1c21e9f4f4155994c06b7c0a87ac9ea4a90`, changes only
`libs/utf/build.zig`, exact predecessor `ba4ddb5f02884d35f35d7cf3ce1c09923f7efce8`.
The previous package API discovery run 52682506390 retained all 56 stable IDs,
both seeded donors and both earlier receipts, but development configuration
failed on one new field (`tables.link_data_sections`). The preceding six
diagnostics are absent. The actual raw ZIP and manifest are durably retained
at `f6393e516991e341aef16d8f69cca036d7170a18` (artifact 18213505278,
62 CRC-checked members, SHA-256 735082c438728385f48edbf0d154c35fdeb6aec48ea4866754a42e8664409002).

The pinned development `Compile.zig` has `function_sections: ?bool = null`
and `data_sections: ?bool = null`, documented to place each item in its own
section and serialized by exact `Build/Serialize.zig` into Configuration fields.
Stable `link_function_sections: bool = false` and `link_data_sections: bool = false`
remain unchanged. Exact-source audit (complete bare Git tree, 20,665 tracked
entries) found only three uses of these removed names in all Zig files,
all adjacent in UTF: tables data sections, object function sections, object
data sections. The other 107 of 110 relevant build link-field references
are Module libc/libcpp fields retained by the pinned dev API, or project
translation support's own `link_system_libs` option. No speculative broader
behavior changes. All three sites explicitly set true on the corresponding
new optional fields, or execute exactly the prior stable statements.

Both exact pinned compilers parsed the final source. Exact local source hash
matches remote blob `abb3ecb114dfc9a1c642243c121a6819808c0f24`.
Independent direct native `section-control.zig` tests 1/1 per compiler,
exit 0, identical raw logs, check explicit true on all three assignments and
the table function-section flag remains at its original default (false stable,
null dev). This is not compilation of the actual UTF package or a link-size
benchmark. Complete raw local audit lines and output digests are retained
in `local-diagnostic.json`. No further full local configuration run was
attempted after the prior unclassified SIGKILL controls.

Upon explicit approval, the distinct `proof/zig18-section-fields-discovery`
ref may activate this exact discovery-only workflow once. It checks the
one-file preimage/postimage, three exact predecessor source trees and retained
older changed blobs, admits the original native/cross provider/export proof
and both previous discovery HOLD receipts. Both previous ZIP checkers ran
against actual local authenticated ZIPs. Same pinned compiler and official
donor archive hashes, one explicit development package root seeded via native
`fetch --save-exact`, nonroot cap-free native AMD64 pinned OCI with no network
during execution; stable and dev package discovery only.

The output must match the same exact 56 sorted distinct IDs. Build helper
exit zero alone does not count: unavailable configuration heading, missing,
empty, duplicate or differing inventory is HOLD. No native package tests,
provider fixture rebuild, timing, cross-execution claim or production pin
change. New failure is not automatic retry authorization.
