# Diagnostic observer lifecycle correction

The initial focused leaf passed both arms at 2fd5acf2, but inspection
of the actual native trace CLI revealed that it calls `eval.run` directly,
bypassing `zxsh.runScript` and its preparation profiler. Therefore the
observer belongs at the outer evaluator API entry, not the preparation
profiler. This candidate restores `prep_profile.zig` byte-for-byte to a0989,
activates in `eval.run` (normal and trace) and `eval.runTest` (single
native coverage witness). Nested entries return a false owner token, do
not reset the outer record and cannot finish it. The first completed
observed API entry owns the unique requested file; do not use multiple
tests with one output path. Worker threads created inside the evaluator
are excluded. The updated leaf adds nested ownership and postnested
operation controls. Native retest pending until a local slot.
