let values: List[Any] = [null, true, 1.5, -7, b"abc", 2ms]
assert values is [null, true, 1.5, -7, b"abc", 2ms]
assert ! (values is [null, true, 2.5, -7, b"abc", 2ms])
assert [b"abc"] is [b"abc"]
assert [2ms] is [2ms]
assert [-3] is [-3]
print "ordinary literals"
