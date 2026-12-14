nominal type Package = {name: Str}
let raw: Any = Package("a")
let p = raw.require(Package)?
print $p.name
