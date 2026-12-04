nominal type Package = {name: Str, version: Int}
type Shape = {name: Str}
let shape: Shape = Package(name: "ok", version: 1)
print $shape.name
