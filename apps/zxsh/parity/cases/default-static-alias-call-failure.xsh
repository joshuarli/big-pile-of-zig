type Source = {b: Int}
proc source() [io] -> Source { defer { print "cleanup" }; print "source"; {b: 4} }
proc fail_default() [io] -> Int { print "default"; let n = 0; 1 / n }
proc f(a: Int = fail_default(), b: Int = 2) [io] -> Int { print "body"; a + b }
let alias = f
print ${alias.call(...source())}
