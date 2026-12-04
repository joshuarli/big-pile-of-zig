nominal type Package = {name: Str}
type Envelope = {items: Map[Package]}
let raw: Any = {items: {["item"]: {wrong: 1}}}
let checked = raw.require(Envelope)?
print "unreached"
