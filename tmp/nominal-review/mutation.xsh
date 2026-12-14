nominal type Package = {name: Str}
var p = Package("old")
p.name = "new"
print $p.name
