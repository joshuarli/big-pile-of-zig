type Item = {name: Str}
type Envelope = {item: Item}
let raw: Any = {item: {["name"]: "abc", ["extra"]: 1}}
let checked = raw.require_stripped(Envelope)?
assert checked.item.name == "abc"
assert raw.require_exact(Envelope) is Err(_)
let numeric: Any = {[1]: "abc"}
assert numeric.require_stripped(Item) is Err(_)

