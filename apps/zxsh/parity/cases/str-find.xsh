pure first(value, needle, start) { value.find(needle, start) }
assert first("abc", "b", 0) == 1
assert first("abc", "", 2) == 2
assert "é:x".find(":") == 2
assert "é:x".find(":", 1) == 2
assert "é:x".find("é", 1) == null
assert "a:b".find("missing") == null
assert "a:b".find("", 3) == 3
assert "a:b".find("", 4) == null
assert "a:b".find("a", -1) == null
assert "".find("") == 0
assert "".find("x") == null
proc start() [io] -> Int { print "start"; return 0 }
proc needle() [io] -> Str { print "needle"; return "x" }
proc receiver() [io] -> Str { print "receiver"; return "éx" }
assert receiver().find(start: start(), needle: needle()) == 2
