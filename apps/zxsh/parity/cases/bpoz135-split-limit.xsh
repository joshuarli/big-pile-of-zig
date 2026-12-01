assert "a,b,c".split(",", 1) == ["a", "b,c"]
assert "a,b,c".split(",", 0) == ["a,b,c"]
assert "a,b,c".split(",", -1) == ["a", "b", "c"]
assert "aé🙂".split("", 2) == ["a", "é", "🙂"]
assert "aé🙂".split("", 1) == ["a", "é🙂"]
assert "aé🙂".split("", 0) == ["aé🙂"]
assert "".split("", 0) == [""]
print "ok"
