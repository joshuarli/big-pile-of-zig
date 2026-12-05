pure lacks(item, values) { item not in values }
assert lacks(3, [1, 2])
assert !lacks("a", ["a", "b"])
print "ok"
