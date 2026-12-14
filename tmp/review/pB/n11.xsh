nominal type Package = {name: Str, tags: List[Str]}
var p = Package(name: "a", tags: ["x"])
let q = p
print ${q.tags.len()}
