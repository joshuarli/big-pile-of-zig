type Doubler = pure(value: Int) -> Int
pure twice(value: Int) -> Int { value * 2 }
let typed: Doubler = twice
let erased: Pure = typed
print (erased.call(2)?.require(Int)?)
