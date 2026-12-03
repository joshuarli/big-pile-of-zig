const bad = -2
let bad_runtime = -2
pure negative() -> Int { -1 }
stream take(n: UInt = if true { -1 } else { 0 }) -> Stream[UInt] { yield n }
let s = take()
print "ready"
for n in s { print $n }
