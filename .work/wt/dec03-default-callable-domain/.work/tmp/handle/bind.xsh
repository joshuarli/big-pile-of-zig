pure identity(n: Int) -> Int { n }
let callback: Pure = identity
print ${callback.call(7).require(Int)?}
