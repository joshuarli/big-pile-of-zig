nominal type Package = {name: Str}
type Shape = {name: Str}
let package = Package("ok")
let plain: Shape = package
let present: Package? = package
assert present != null
assert plain.name == "ok"
print $package.name $plain.name
