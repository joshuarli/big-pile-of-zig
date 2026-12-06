# Origin: Z4 gate review (BPOZ-279), checked against Rust XSH 2c92eebef:
# a constant record of nested constants whose type exceeds the limit is
# rejected with check.local-inference at the declaration.
const C0 = {f0: 1, f1: 1, f2: 1, f3: 1, f4: 1, f5: 1, f6: 1, f7: 1, f8: 1, f9: 1, f10: 1, f11: 1, f12: 1, f13: 1, f14: 1, f15: 1}
const C1 = {a0: C0, a1: C0, a2: C0, a3: C0}
const C2 = {a0: C1, a1: C1, a2: C1, a3: C1}
const C3 = {a0: C2, a1: C2, a2: C2, a3: C2}
const C4 = {a0: C3, a1: C3, a2: C3, a3: C3}
const C5 = {a0: C4, a1: C4, a2: C4, a3: C4}
const C6 = {a0: C5, a1: C5, a2: C5, a3: C5}
print "ok"
