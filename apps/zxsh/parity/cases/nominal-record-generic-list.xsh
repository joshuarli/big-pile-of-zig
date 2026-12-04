nominal type Package = {name: Str}
pure keep(value) { value }
let items = keep([Package("kept")])
assert items[0].name == "kept"
print "ok"
