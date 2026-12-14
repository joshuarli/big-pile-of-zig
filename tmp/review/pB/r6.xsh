type Holder = {maybe: Int?, label: Str}
var {label: name, ..}: Holder = {maybe: null, label: "before"}
name = 3
print "x"
