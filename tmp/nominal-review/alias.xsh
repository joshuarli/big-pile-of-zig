nominal type Package = {name: Str}
type Alias = Package
let p: Alias = Package("yes")
let q: Package = p
print $q.name
