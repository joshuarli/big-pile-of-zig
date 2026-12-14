nominal type Package = {name: Str}
let raw: Any = {name: "a", extra: 1}
let p = raw.require(Package)?
print $p.name
