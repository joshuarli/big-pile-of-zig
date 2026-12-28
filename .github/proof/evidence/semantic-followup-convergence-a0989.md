# ZXSH diagnostic follow-up convergence dry review

No source integration was performed. The reference refresh remains a separate qualification decision. Exact base 5ede56077bb4ad90232b7aa54f4775842647c6e4 tree d5a3d6c3f37fd27343eae4118609bed160ac7480; exact proposed convergence parent a0989daa534cfb2faf99ebbcbb8dd8b12c4f9d35 tree 5a03b1b766cc8b6379b568dc2dea16c69929cd17. Verified actual Git objects with partial fetch and git merge-file --diff3, not a textual guess. Four independent staged commits:

* worker temp: 39f138576c433b39c661b5a8d455704ea01c1805 tree 6ce86fb2cb853f5ab62b067b92a675a652e2a0ef.
* optional Result: 1b218b95be7ca49a0e9778f1a598960b5863b7b4 tree 4682fda1436e022c26e705c55c5bf53a21d1029d.
* module completion: b6f3eee6910b7eedf6ddba0239bc97f10d5d71d4 tree cb17a2d4c40c1b34ea35a185efc53012a9ee96d4.
* contextual list: ab31fe39cd452081fe95725c1db42ebd76edba89 tree cbc06f1adbae15ab341abcc84f34c4569a5b9a5f.

All six shared files have **identical** blobs on 5ede and a0989, despite the latter's other fleet changes. Worker source merges all four files clean and hashes equal their staged blobs. Optional then module merged checker clean at c6d6e272bd868f17d0d27abaaea574e6ab0e2a5f. List introduces one and only one textual conflict, at checkPlaceAssignment. Retain the optional Result contextual expression and add append_context:

    const contextual = enum_value or value_kind == .scalar_match or (value_kind == .if_expr and self.isList(target_ty)) or
        (self.isOptionalResultType(target_ty) and (contextualResultConstructor(value) or value_kind == .if_expr or value_kind == .if_let_expr)) or
        held == .pure_handle or self.facts.table.desc(held) == .callable;
    const append_context = op == .add and self.contextualListAppend(value, target_ty);

The succeeding expected argument condition already includes append_context in the merged text; explicitly retain it. Both assignment context branches target distinct types/op (Optional Result set vs List append). No global type assignability changes. CheckArgTypeAt module lift and optional Result constructors do not overlap; lexical match and list-equality helpers remain independent.

| Path | Exact a0989/base blob | Resolved dry blob |
| --- | --- | --- |
| apps/zxsh/src/check.zig | f4331249ea957d21dbbf5cb6ad88a4dab7eadfd8 | 37647f4fb076a21e35a856f7bfe204c1a744158e |
| apps/zxsh/src/eval.zig | 52217b7601a38eb3019f33b639be5fb0b649403d | 4a0548b14a694fe354e86147d0c9016a760228ad |
| apps/zxsh/src/verify.zig | fc906ff2c5593d6f5aa598425b3097ffbf6e3ef2 | f408e8e6ea916e5ca3c9a606f1b13bbffd0895ed |
| apps/zxsh/src/main_xsht.zig | e369b50265dfad13d8c7983723a3b5771747fc80 | 31872bbf0f2a80e64d920e79631245cf89aa120b |
| apps/zxsh/src/tests.zig | dea969549635f5d17d44a8e94dd05a4a0aa651c4 | 0edf86fbd4c19a691174b7c09c8409d079580ba6 |
| apps/zxsh/parity/selection.tsv | d8e851b466a394af8b30558ff8ab04bc20dddfb5 | ab3aac18ae9851257ca77d7a4bcec4b4eceea316 |

The selection files in each branch are an exact base-file prefix plus appended rows. Concatenate a0989/base and suffixes in worker, optional, module, list order: 6042 -> 6043 (+1) -> 6064 (+21) -> 6101 (+37) -> 6149 (+48). No collisions, removed IDs or modified existing rows. The new path sets have respectively 2/24/47/47 additions (fixtures and scope-specific proof packets), total 120, no collisions between each other or with target changes. Modified sets overlap target zero times. Dry combined checker and selection pass git diff --no-index --check.

Do not substitute this dry review for compilation. Worker four exact changed Zig sources did pass pinned 0.17.1 ast-check (payload aa10ce205950818f20af75b6a34c9b1adeca1e0badb976377a2e37fe0bdde051); no new full product or unit execution yet. Review source after reference proof resolution, then converge only on the exact selected/published reference source, preserve all target pin and proof history. Build once, qualify actual supported static-musl product, all 107 new paired selections and protected inventory before independent promotion. Reproduce 46 diff/cmp first-refusal families and original module-match/native groups, inspect successor gaps without suppressing diagnostics. In particular preserve unchanged original negative controls, runtime UInt suffix error/late effects, forced-worker-parent reap and allocation tests. Verify no regression to existing 6042 paired IDs, native inventory, prepared verifier and ratchets. Four-branch convergence is separate from the older 7abd semantic batch and tooling coverage lanes; their checker/selection hunks still require independently coordinated semantic rebase. Root owns release and merge decisions.
