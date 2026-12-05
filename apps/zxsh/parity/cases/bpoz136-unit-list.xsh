pure unit() -> Unit {}
pure box(value) { [value] }
let boxed = box(unit())
let units = [unit(), unit()]
let declared: List[Unit] = [unit()]
let joined = declared + boxed
print ${boxed.len()} ${units.len()} ${joined.len()}
for item in units { print "item" }
let first = units[0]
let same = first == unit()
let equal = joined == units
print $same $equal
assert boxed == units
