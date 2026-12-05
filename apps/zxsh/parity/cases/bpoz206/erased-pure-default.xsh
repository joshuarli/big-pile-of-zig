type Scale = pure(value: Int) -> Int
pure double(value: Int = 2) -> Int { value * 2 }
let scale: Scale = double
let handle: Pure = scale
print ${handle.call().require(Int)?}
