pure unit() -> Unit {}
pure maybe(flag: Bool) { if flag { unit() } else { null } }
let present = maybe(true)
let missing = maybe(false)
let a = present == null
let b = missing == null
print $a $b
let declared: Unit? = unit()
let empty: Unit? = null
let c = declared == unit()
let d = empty == present
print $c $d
let filled = missing ?? unit()
let e = filled == unit()
print $e
if present != null { print "present" }
assert empty == unit()
