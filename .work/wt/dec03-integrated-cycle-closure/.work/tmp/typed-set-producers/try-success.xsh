let got = try { set.from([1, 2]) | set.from([2, 3]) }
assert got? == set.from([1, 2, 3])
