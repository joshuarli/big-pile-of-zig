pure tail(values) { values[1..] }
let one: NonEmpty[Int] = [42]
let direct: List[Int] = one[1..]
let inferred: List[Int] = tail(one)
assert direct.len() == 0
assert inferred.len() == 0
assert one.len() == 1
print "ok"
