nominal type Package = {name: Str, version: Int}
type Shape = {name: Str}
pure render(item: Shape) -> Str { item.name }
let package = Package(name: "ok", version: 1)
print ${render(package)}
