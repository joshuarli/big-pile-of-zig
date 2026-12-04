var input = "a,b,c"
var separator = ","
proc limit() -> Int { input = "changed"; separator = ":"; 1 }
let parts = input.split(separator, maxsplit: limit())
assert parts == ["a", "b,c"]
print "ok"
