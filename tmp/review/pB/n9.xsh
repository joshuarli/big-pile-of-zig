nominal type Package = {name: Str}
let raw: Any = {name: 1}
let p = raw.require(Package)?
print "x"
