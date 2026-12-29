let values = json.decode("[null, true, 1.5]")?
assert values is [null, true, 1.5]
assert ! (values is [null, true, 2.5])
assert [b"abc"] is [b"abc"]
assert [2ms] is [2ms]
print "ok"
