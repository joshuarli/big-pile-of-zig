nominal type Package = {name: Str}
type Shape = {name: Str}
let a: List[Shape] = [Package("a")]
print ${a[0].name}
