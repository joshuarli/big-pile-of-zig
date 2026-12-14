nominal type Package = {name: Str}
let a: Package? = null
print ${a?.name ?? "none"}
