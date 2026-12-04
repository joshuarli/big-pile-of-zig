pure project(value) { if value != null { value.parent() } else { null } }
pure relay(value) { project(value) }
let relative: RelPath = p"relative/leaf"
let present: Path? = p"/present/leaf"
let absent: Path? = null
let a: Path = project(p"/plain/leaf")
let b: RelPath = relay(relative)
let c: Path? = project(present)
let d: Path? = project(absent)
let e: Null = relay(null)
assert a == p"/plain"
assert b == p"relative"
assert c == p"/present"
assert d == null
assert e == null
pure reverse(value) { if value == null { null } else { value.parent() } }
let reversed: RelPath = reverse(relative)
let null_reverse: Null = reverse(null)
assert reversed == p"relative"
assert null_reverse == null
pure normalize(value) { if value != null { value.normalize() } else { null } }
let clean: RelPath = normalize(relative)
let no_clean: Null = normalize(null)
assert clean == p"relative/leaf"
assert no_clean == null
print "ok"
