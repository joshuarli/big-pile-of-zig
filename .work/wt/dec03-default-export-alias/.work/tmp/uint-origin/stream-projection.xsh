const bad = -2
let bad_runtime = -2
pure negative() -> Int { -1 }
stream take(n: UInt = {value: -1}.value) -> Stream[UInt] { yield n }
let s = take()
print "ready"
for n in s { print $n }
