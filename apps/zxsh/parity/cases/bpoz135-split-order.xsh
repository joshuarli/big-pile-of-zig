var text = "old,tail"
var separator = ","
proc change_separator() -> Str { text = "changed"; "," }
proc change_limit() -> Int { separator = ":"; 1 }
assert text.split(change_separator()) == ["old", "tail"]
assert "a,b,c".split(separator, change_limit()) == ["a", "b,c"]
print "ok"
