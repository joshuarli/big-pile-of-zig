pure cut(value, start, end) { value[start..end] }
assert cut("aé🦀z", 1, -1) == "é🦀"
assert cut(b"a\xffbc", 1, -1) == b"\xffb"
assert cut([1, 2, 3], 1, -1) == [2]
print "ok"
