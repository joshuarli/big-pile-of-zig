# Origin: Rust XSH 2c92eebef tests/xsh/checker-boundaries.xsh
# wide_shared_types_obey_the_type_size_limit and
# wide_type_size_boundary_checks_and_rejects: an annotation whose type expands
# past 65536 nodes is rejected where it is written.
type Leaf = {f0: Int, f1: Int, f2: Int, f3: Int, f4: Int, f5: Int, f6: Int, f7: Int, f8: Int, f9: Int, f10: Int, f11: Int, f12: Int, f13: Int, f14: Int, f15: Int}
type L1 = {a0: Leaf, a1: Leaf, a2: Leaf, a3: Leaf}
type L2 = {a0: L1, a1: L1, a2: L1, a3: L1}
type L3 = {a0: L2, a1: L2, a2: L2, a3: L2}
type L4 = {a0: L3, a1: L3, a2: L3, a3: L3}
type R = {m0: L4, m1: L4, m2: L4, m3: L4, m4: L4, m5: L4, m6: L4, m7: L4, m8: L4, m9: L4, m10: L4, m11: L4, m12: L4, m13: L4, n0: L3, n1: L3, n2: L3, o0: L1, p0: Leaf, q0: Int, q1: Int, q2: Int, q3: Int, q4: Int}
type L5 = {a0: L4, a1: L4, a2: L4, a3: L4}
type L6 = {a0: L5, a1: L5, a2: L5, a3: L5}
pure id(x: R) -> Int { 0 }
pure count(x: List[L6]) -> Int { x.len() }
let xs: List[L6] = []
print (count(xs))
