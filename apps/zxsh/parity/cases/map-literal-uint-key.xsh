let values: Map[UInt, Int] = {[1]: 2, [2]: 3}
assert values.get(1)? == 2
assert values.get(2)? == 3
print "ok"
