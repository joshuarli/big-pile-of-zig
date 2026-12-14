nominal type Package = {name: Str}
let a: Package | Int = Package("a")
print ${a is Package}
