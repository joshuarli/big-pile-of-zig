pure twice(value: Int) -> Int { value * 2 }
let callable: Pure = twice
let held = callable.call(2)
print (callable.call(3).require(Int)?)
print (held.require(Int) ?? 0)
