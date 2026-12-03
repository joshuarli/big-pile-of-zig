let start: Any = 1
let end: Any = 3
assert [0, 1, 2, 3][(start.require(Int)?)..end.require(Int)?] == [1, 2]
print "ok"
