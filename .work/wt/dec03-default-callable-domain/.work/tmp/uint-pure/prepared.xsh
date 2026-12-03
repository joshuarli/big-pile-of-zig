pure divide(n: Int) -> Int { 1 / n }
pure target(first: Int = divide(0), count: UInt = -1) -> Int { first + count }
let handle: Pure = target
print ${handle.call().require(Int)?}
