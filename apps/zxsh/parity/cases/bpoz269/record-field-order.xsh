# Origin: BPOZ-269. A record type sorts its field names once when it is
# interned; a type and a literal that list fields out of order agree, and
# field access sees the same fields.
type Mixed = {f10: Int, f2: Int, b: Int, f1: Int, a10: Int, a9: Int, z: Int, f0: Int, a1: Int}
let m = Mixed(a1: 0, f0: 1, z: 2, a9: 3, a10: 4, f1: 5, b: 6, f2: 7, f10: 8)
let r = {f10: 0, f2: 1, b: 2, f1: 3, a10: 4, a9: 5, z: 6, f0: 7, a1: 8}
print (f"{m.f10} {m.f2} {m.b} {m.f1} {m.a10} {m.a9} {m.z} {m.f0} {m.a1}")
print (f"{r.f10} {r.f2} {r.b} {r.f1} {r.a10} {r.a9} {r.z} {r.f0} {r.a1}")
print (m.f10 + r.f10)
let same: Mixed = r
print (same == m)
