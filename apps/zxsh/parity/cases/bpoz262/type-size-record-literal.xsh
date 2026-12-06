# Origin: Rust XSH 2c92eebef tests/xsh/checker-boundaries.xsh
# inferred_wide_record_types_obey_the_type_size_limit: a record literal whose
# type expands past 65536 nodes is rejected.
type Leaf = {f0: Int, f1: Int, f2: Int, f3: Int, f4: Int, f5: Int, f6: Int, f7: Int, f8: Int, f9: Int, f10: Int, f11: Int, f12: Int, f13: Int, f14: Int, f15: Int}
type L1 = {a0: Leaf, a1: Leaf, a2: Leaf, a3: Leaf}
type L2 = {a0: L1, a1: L1, a2: L1, a3: L1}
type L3 = {a0: L2, a1: L2, a2: L2, a3: L2}
type L4 = {a0: L3, a1: L3, a2: L3, a3: L3}
type L5 = {a0: L4, a1: L4, a2: L4, a3: L4}
pure wide(v0: L5, v1: L5, v2: L5, v3: L5, v4: L5, v5: L5, v6: L5, v7: L5, v8: L5, v9: L5, v10: L5, v11: L5, v12: L5, v13: L5, v14: L5) -> Int {
  let _ = {v0: v0, v1: v1, v2: v2, v3: v3, v4: v4, v5: v5, v6: v6, v7: v7, v8: v8, v9: v9, v10: v10, v11: v11, v12: v12, v13: v13, v14: v14}
  0
}
