# Origin: Z4 gate review (BPOZ-279), checked against Rust XSH 2c92eebef:
# a record spread whose type exceeds the limit is rejected with
# check.type-size at the literal (src/sema/check/expr.rs).
type Leaf = {f0: Int, f1: Int, f2: Int, f3: Int, f4: Int, f5: Int, f6: Int, f7: Int, f8: Int, f9: Int, f10: Int, f11: Int, f12: Int, f13: Int, f14: Int, f15: Int}
type L1 = {a0: Leaf, a1: Leaf, a2: Leaf, a3: Leaf}
type L2 = {a0: L1, a1: L1, a2: L1, a3: L1}
type L3 = {a0: L2, a1: L2, a2: L2, a3: L2}
type L4 = {a0: L3, a1: L3, a2: L3, a3: L3}
type L5 = {a0: L4, a1: L4, a2: L4, a3: L4}
pure wide(v0: L5, v1: L5, v2: L5, v3: L5) -> Int {
  let inner = {v0: v0, v1: v1}
  let _ = {...inner, v2: v2, v3: v3}
  0
}
print "ok"
