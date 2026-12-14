Testing the four `fixtures/container/*` cases permission-free on Lisa to observe how body-derived `std.ArrayList` behaves without legacy corpus permissions.
Measuring iteration counts and first unproven sites on `container/element_invalid` and `container/element_valid` permission-free on Lisa.
Applied the `load_cell` empty-wildcard preservation fix and running `intern_growth_valid__loop_1` and the permission-free `container/element_invalid` and `container/slice_invalid` fixtures on Lisa.
Running the full AIR (405) and score (34) unit suites locally and verifying Slice 1 (ArrayList slice.ptr/slice.len/remap/wildcard growth fixes) against the 112 historical controls and 57 variants on Lisa.
All 405 AIR tests and 34 score tests passed locally; waiting for the Lisa historical controls and 57-variant score run to complete.
Generalized `slice_elem_val` concrete element loading (removing the `intern.Pool.Chunk` named-API check and `corpus.intern_pool` gate while preserving `slice-element-bounds` on invalid accesses); running all 15 `intern` variants on Lisa now.
Checking the permission-free `intern_destroy_invalid` / `intern_growth_valid` client pair on Lisa to verify R1 rejection and valid acceptance without corpus permissions.
Running the full AIR (406) and score (34) unit suites locally and verifying Slice 2 against the 112 historical controls and 57 variants on Lisa.
All 406 AIR tests and 34 score tests passed locally; waiting for the Lisa 112 historical controls and 57 variants run to complete.
Profiling the exact AIR instruction tags executed during a single non-splitting `put` call on Lisa to scope the parametric whole-call summary design.
Implemented `parametric_summary.py` and wired it into `checker.py` (`test_summary_general.py` 38/38 passed); running 2/40/1,000-key B-tree benchmarks in `patterns` and `general` modes on Lisa now.
Checking the exact instruction that disqualified `put`'s parametric summary recording on `keys_40`.
Inspecting why `btree.map.*.put` was disqualified during parametric recording on `keys_40`.
Fixed the `node.operands` vs type-prefixed `operands` bug in `param_record_instruction`; re-running 2/40/1,000-key B-tree benchmarks on Lisa now.
Inspecting `put`'s recorded parametric summary and any disqualification site on `keys_40`.
Checking which step in `put`'s 66-step parametric summary failed during replay on `keys_40`.

Printing step 24 of `put`'s parametric summary to see why `cmp_gt` evaluated to `True`.
Waiting for the `2/40/1000`-key benchmark on Lisa to finish.
Waiting for the `keys_40` parametric-summary diagnostic on Lisa.
Waiting for the function-name breakdown on `keys_40`.
Waiting for the per-call `put` trace on `keys_40`.
Waiting for the failing-step trace on `put` replay.
Waiting for the `countWindows` symbolic trace on Lisa.
Waiting for the `2/40/1000`-key run on Lisa after the `br` propagation fix.
Waiting for the `2/40/1000`-key run on Lisa after the `SymArg` binding fix.
Waiting for the `keys_40` check on Lisa.

Waiting for the `keys_40` result after the `try` propagation fix.
Waiting for `keys_40` after the `ret_load` payload prefix fix.
Waiting for the `keys_1000` run on Lisa.
Waiting for the per-call `put` trace on `keys_1000`.
Waiting for the `keys_1000` trace up to 150k visits to finish.
Waiting for the callee visit breakdown inside `put #35` and `put #47`.
Waiting for the first-unproven trace on `keys_1000`.
