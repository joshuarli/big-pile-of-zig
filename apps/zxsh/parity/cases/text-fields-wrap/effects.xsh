proc text() [io] -> Str { print "receiver"; "a,b,c" }
proc separator() [io] -> Str { print "separator"; "," }
proc limit() [io] -> Int { print "limit"; 1 }
let pieces = text().split(separator: separator(), maxsplit: limit())
assert pieces == ["a", "b,c"]
proc source() [io] -> Str { print "source"; "ab" }
proc old() [io] -> Str { print "from"; "a" }
proc new() [io] -> Str { print "to"; "X" }
let changed = source().translate(to: new(), from: old())
assert changed == "Xb"
