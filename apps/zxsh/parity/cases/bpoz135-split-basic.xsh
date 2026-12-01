assert "a,,b,".split(",") == ["a", "", "b", ""]
assert "plain".split(",") == ["plain"]
assert "".split(",") == [""]
print "ok"
