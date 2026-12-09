pure twice(value: Int) -> Int { value * 2 }
let callable: Pure = twice
print (callable.call(2)?.require(Int)?)
