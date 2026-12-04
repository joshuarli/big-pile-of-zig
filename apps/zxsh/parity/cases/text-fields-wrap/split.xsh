assert "a,b,c".split(",", maxsplit: 1) == ["a", "b,c"]
assert "a,b,c".split(separator: ",", maxsplit: 0) == ["a,b,c"]
assert "a,b,c".split(",", -1) == ["a", "b", "c"]
assert "hé😀".split("", maxsplit: 1) == ["h", "é😀"]
assert "".split("") == []
print "ok"
