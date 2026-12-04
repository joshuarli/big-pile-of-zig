nominal type Package = {name: Str}
pure keep(value) { value }
print "unreached"
let item: Package = keep({name: "ordinary"})
