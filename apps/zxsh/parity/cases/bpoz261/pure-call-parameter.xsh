pure twice(value: Int) -> Int { value * 2 }
proc go(callable: Pure) -> Int { callable.call(2)?.require(Int)? }
print (go(twice))
