type Input = {x: Str?}
type Inner = {y: Str?}
type Outer = {x: Inner}
type ListInput = {x: List[Str?]}
type MapInput = {x: Map[Str, Str?]}
let present: Input = {x: "hi"}
print (present.x ?? "none")
let nested: Outer = {x: {y: "hi"}}
assert nested.x.y == "hi"
let list: ListInput = {x: ["hi"]}
assert list.x[0] == "hi"
let mapping: MapInput = {x: {["k"]: "hi"}}
assert mapping.x.get("k")? == "hi"
pure show(value: Input) -> Str { value.x ?? "none" }
pure make() -> Input { {x: "hi"} }
assert show({x: "hi"}) == "hi"
assert make().x == "hi"
var changed: Input = {x: null}
changed = {x: "hi"}
assert changed.x == "hi"
