pure tail(value, start) { value[start..] }
assert tail("aé🙂", 1) == "é🙂"
assert tail(b"a\xffz", -2) == b"\xffz"
assert tail([1, 2, 3], 1) == [2, 3]
print "ok"
