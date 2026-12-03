pure pack(a: Int, b: Int = 2, c: Int = 3) -> Int { 100 * a + 10 * b + c }
let p: Pure = pack
print ${p.call(1).require(Int)?}
print ${p.call(1, 4).require(Int)?}
print ${p.call(1, 4, 5).require(Int)?}
