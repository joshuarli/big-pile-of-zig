nominal type Package = {name: Str}
pure first(xs) { xs[0] }
let item = first([Package("kept")])
print $item.name
