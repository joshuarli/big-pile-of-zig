type Holder = {maybe: Int?, label: Str}
let {label: name, ..}: Holder = {maybe: null, label: "before"}
name = "x"
print "x"
