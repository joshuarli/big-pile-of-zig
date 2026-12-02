let initial: UInt = 2
let present: UInt? = initial
let missing: UInt? = null
assert (present ?? -1) == 2
print ${missing ?? -1}
