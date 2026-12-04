nominal type Package = {name: Str}
pure keep(value) { value }
let item: Package = keep(Package("kept"))
print $item.name
