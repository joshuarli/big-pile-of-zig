let integers: Map[Int, Str] = {[1]: "one"}
let flags: Map[Bool, Int] = {[true]: 1}
let delays: Map[Duration, Int] = {[3ms]: 1}
let paths: Map[Path, Int] = {[p"src"]: 1}
let unsigned: Map[UInt, Str] = {[1]: "one"}
assert 1 in integers
assert true in flags
assert 3ms in delays
assert p"src" in paths
assert 1 in unsigned
assert 2 not in integers
print "checked"
