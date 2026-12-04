nominal type Package = {name: Str}
type Envelope = {items: Map[Package]}
let raw: Any = {items: {[1]: {name: "valid"}}}
let checked = raw.require(Envelope)?
print "unreached"
