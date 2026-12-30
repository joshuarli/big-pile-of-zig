# Residual written-grep frontier (mapping only)

The following four exact IDs remain unsupported in both authenticated full
6004364f native outcome maps. No edits for these IDs are included in the
scope implementation or its matcher unit proof. The additional
`residual-oracle.json` contains ten actual direct CLI controls from the
pinned b293 Rust XSHT binary 31195b588f95abbe7d0a9678a82fcfe165e9e5ca032b5eac3f4054b7f39a0b6c.
All expected source, stdout/stderr/status and resulting bytes were observed,
not inferred. Refactor outputs also passed actual parse-only desugar.

| Exact held native ID | Actual oracle and current source disposition |
|---|---|
| tests/xsh/grep-tool.xsh::test_grep_list_pattern_tests_distinguish_exact_lengths_rest_and_nested_elements | Actual frozen 310-byte fixture blob 0e78c5cd9163da3e5cc3d50ecd84e06394bd41f6. Three queries match exactly lines 2, 3, 5 respectively. The current matcher already has exact/rest/nested list-pattern arms for pattern-test expressions; recheck actual current product and source parser before adding duplicate matcher logic. The complete fixture also contains a commented ordinary match with a binding/rest arm. |
| tests/xsh/grep-tool.xsh::test_grep_pattern_aliases_match_whole_subject_aliases_without_losing_precedence | The whole alias query matches only line 1; the per-alternative alias query matches only line 2. Current matcher admits pattern-test scalar matches only; ordinary match aliases and ordered branch bodies need a deliberate authored pattern view. Never reduce a whole alias to a flattened alternatives list. |
| tests/xsh/grep-tool.xsh::test_grep_and_refactor_value_pipeline_holes_preserve_explicit_argument_placement | Actual named-hole query matches one; wrong label returns status1 and zero matches. Exact same refactor returns one change and byte-identical UTF-8 source. Current parser represents written value pipelines as a synthetic block with pipeline_input and hole name; matching that lowered/bare callback shape would erase the authored placement. |
| tests/xsh/grep-tool.xsh::test_refactor_value_pipeline_holes_retains_optional_calls_and_result_boundaries | Actual result and optional-receiver templates remove all uppercase metavariables and end with byte-identical written source, independently parse clean. Actual intermediate CLI presentation parenthesizes the result call or optional receiver before final formatting; the wire and final bytes are frozen separately. |

Next independent source tranche should first establish whether the three
list pattern controls now work on the combined product. Then treat ordinary
match alias structure and value-pipeline written hole reconstruction as
separate real matcher mechanisms, keeping the latter's explicit labels,
positions, optional receiver and result boundary. This is not a claim of
progress on those four native IDs or a request to start another graph.
