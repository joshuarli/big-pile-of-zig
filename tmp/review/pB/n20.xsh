nominal type Package = {name: Str}
let p = Package("a")
let r: Record = p
print ${r.keys().len()}
