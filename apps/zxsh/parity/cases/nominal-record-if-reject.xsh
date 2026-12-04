nominal type Package = {name: Str}
let value: Package = if true { {name: "ordinary"} } else { Package("yes") }
print "unreached"
