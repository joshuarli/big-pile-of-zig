# Exact diagnostic candidate build

This separate one-job workflow is for reproducing #44/#48/#64 and other
candidate gaps without waiting for the complete native qualification.
It uses the actual prior observed candidate source 5ede56077bb4ad90232b7aa54f4775842647c6e4,
tree d5a3d6c3f37fd27343eae4118609bed160ac7480, and the frozen source-built
b2930301 reference. The shared split driver's `prepare first` phase performs
the exact native-feature ReleaseSafe static-musl source build and ABI
admission using the authenticated source artifact and pinned image. It does
not run native, frontier, paired, consumer or release qualification. The
product digests are compared with those in original run 52219971823,
candidate-second 161483351948. A differing binary remains an explicitly
different exact-source build; it cannot inherit the prior result.

The artifact `zxsh-diagnostic-products` is uploaded before explicit
labelled-container cleanup. Its executable bytes, provenance, actual/previous
digest lists and equality report are retained; these are **diagnostic
experimental products only**, never a release, a pin change or evidence of
full compatibility. Read-only reproduction on a compatible environment may
use them after authenticating their exact bytes and source. The final
two-run qualification workflow remains separate. The draft branch
`proof/zxsh-b293-diagnostic-draft` is intentionally not an activation branch;
only the coordinator may move the explicitly approved
`proof/zxsh-b293-diagnostic-build` ref to start a runner.
