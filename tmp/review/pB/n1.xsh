nominal type Package = {name: Str}
let a = Package("a")
let b = Package("a")
print ${a == b}
print ${a == {name: "a"}}
