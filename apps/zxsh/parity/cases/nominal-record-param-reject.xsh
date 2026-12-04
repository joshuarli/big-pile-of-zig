nominal type Package = {name: Str}
pure accept(value: Package) -> Str { value.name }
let raw = {name: "ordinary"}
print "unreached"
let value = accept(raw)
