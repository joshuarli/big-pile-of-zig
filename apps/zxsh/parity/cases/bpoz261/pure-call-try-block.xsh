pure twice(value: Int) -> Int { value * 2 }
let callable: Pure = twice
let r = try { callable.call(2)? }
print "x"
