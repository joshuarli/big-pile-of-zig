# Origin: Z4 gate review (BPOZ-279), checked against Rust XSH 2c92eebef:
# an enum is Type::Tag, a leaf of size 1 whatever its payloads hold
# (Type::for_each_child, src/sema/types.rs), so it is accepted in a parameter and in List[E].
type Leaf = {f0: Int, f1: Int, f2: Int, f3: Int, f4: Int, f5: Int, f6: Int, f7: Int, f8: Int, f9: Int, f10: Int, f11: Int, f12: Int, f13: Int, f14: Int, f15: Int}
type L1 = {a0: Leaf, a1: Leaf, a2: Leaf, a3: Leaf}
type L2 = {a0: L1, a1: L1, a2: L1, a3: L1}
type L3 = {a0: L2, a1: L2, a2: L2, a3: L2}
type L4 = {a0: L3, a1: L3, a2: L3, a3: L3}
type L5 = {a0: L4, a1: L4, a2: L4, a3: L4}
enum E { A(L5), B(L5), C(L5), D(L5) }
pure f(e: E) -> Int { 0 }
let xs: List[E] = []
print "ok"
