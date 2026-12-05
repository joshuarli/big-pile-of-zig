type Scale = pure(value: Int) -> Int
pure double(value: Int) -> Int { value * 2 }
let scale: Scale = double
let handle: Pure = scale
assert handle.call(10).require(Int)? == 20
