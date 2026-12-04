nominal type Package = {name: Str}
type Envelope = {items: Map[Package]}
let raw: Any = {items: {["z"]: {wrong: 1}, ["a"]: {wrong: 2}}}
let checked = raw.require(Envelope)?
print "unreached"
