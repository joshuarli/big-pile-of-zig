proc mark(label: Str, value: Int) [io] -> Int { print $label; value }
proc f(a: Int = mark("default", 1), b: Int = 2) [io] -> Int { print "body"; a + b }
let record = {b: mark("spread", 4)}
print ${f(...record, a: mark("named", 3))}
print ${f()}
