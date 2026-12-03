pure gather(values) { collect { yield 1; yield @values; yield 4 } }
assert gather(values: [2, 3]) == [1, 2, 3, 4]
assert gather([]) == [1, 4]
