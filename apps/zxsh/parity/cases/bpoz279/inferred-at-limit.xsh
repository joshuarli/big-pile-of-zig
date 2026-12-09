# Origin: Z4 gate review (BPOZ-279), checked against Rust XSH 2c92eebef:
# a list of a 65,535-node record and Ok of a 65,534-node record are
# exactly 65,536 nodes and are accepted.
type Leaf = {f0: Int, f1: Int, f2: Int, f3: Int, f4: Int, f5: Int, f6: Int, f7: Int, f8: Int, f9: Int, f10: Int, f11: Int, f12: Int, f13: Int, f14: Int, f15: Int}
type L1 = {a0: Leaf, a1: Leaf, a2: Leaf, a3: Leaf}
type L2 = {a0: L1, a1: L1, a2: L1, a3: L1}
type L3 = {a0: L2, a1: L2, a2: L2, a3: L2}
type L4 = {a0: L3, a1: L3, a2: L3, a3: L3}
type R = {m0: L4, m1: L4, m2: L4, m3: L4, m4: L4, m5: L4, m6: L4, m7: L4, m8: L4, m9: L4, m10: L4, m11: L4, m12: L4, m13: L4, n0: L3, n1: L3, n2: L3, o0: L1, p0: Leaf, q0: Int, q1: Int, q2: Int}
type S = {m0: L4, m1: L4, m2: L4, m3: L4, m4: L4, m5: L4, m6: L4, m7: L4, m8: L4, m9: L4, m10: L4, m11: L4, m12: L4, m13: L4, n0: L3, n1: L3, n2: L3, o0: L1, p0: Leaf, q0: Int, q1: Int}
pure f(v: R) -> Int {
  let xs = [v]
  xs.len()
}
pure g(v: S) -> Int {
  let r = Ok(v)
  0
}
print "ok"
