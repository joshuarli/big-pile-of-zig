type Source = {b: Int}
proc source() [io] -> Source { defer { print "cleanup" }; print "source"; {b: 4} }
proc named() [io] -> Int { print "named"; 3 }
proc f(a: Int = 1, b: Int = 2) [io] -> Int { print "body"; a + b }
print ${f(...source(), a: named())}
