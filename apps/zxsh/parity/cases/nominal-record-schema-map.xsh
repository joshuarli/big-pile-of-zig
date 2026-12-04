nominal type Package = {name: Str}
type Envelope = {items: Map[Package]}
let raw: Any = {items: {["item"]: {name: "valid"}}}
let checked = raw.require(Envelope)?
print ${checked.items.get("item")?.name}
