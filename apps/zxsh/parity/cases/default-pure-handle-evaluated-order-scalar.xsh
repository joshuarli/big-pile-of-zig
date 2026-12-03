pure first() -> Int { -1 }
pure later(n: Int) -> Int { 1 / n }
pure take(item: UInt = first(), next: Int = later(0)) -> Int { next }
let handle: Pure = take
print ${handle.call().require(Int)?}
