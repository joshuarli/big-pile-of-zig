assert " alpha::beta::gamma ".fields(delimiter: "::") == [" alpha", "beta", "gamma "]
assert " a  b\té ".fields() == ["a", "b", "é"]
assert "a,,b".fields(",") == ["a", "b"]
assert "".fields(delimiter: "") == []
assert "héllo wörld".wrap(4) == ["héll", "o", "wörl", "d"]
assert "a\n\nb\n".wrap(width: 5) == ["a", "", "b", ""]
assert "".wrap(5) == []
print "ok"
