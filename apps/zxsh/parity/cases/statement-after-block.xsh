pure f(x: Int) -> Int { x }print f(1)
if true { print "a" }print "b"
if false { } else if true { print "c" }print "d"
while false { }print "w"
for x in ["e"] { print x }print "f"
guard true else { exit 1 }print "g"
let r = {a: 1}print r.a
