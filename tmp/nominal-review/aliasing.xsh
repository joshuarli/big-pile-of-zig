nominal type Package = {name: Str}
type Shape = {name: Str}
let original: List[Package] = [Package("original")]
var copy: List[Shape] = original
copy[0] = {name: "changed"}
let p: Package = original[0]
print $p.name $copy[0].name
