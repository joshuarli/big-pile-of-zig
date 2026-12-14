nominal type Package = {name: Str}
let a: Any = Package("a")
print ${a is Package}
