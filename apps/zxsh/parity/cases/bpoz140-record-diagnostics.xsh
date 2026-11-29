type Input = {x: Str?}
type Inner = {y: Str}
type Outer = {x: Inner}
type ListInput = {x: List[Str?]}
let invalid: Input = {x: 42}
let nested: Outer = {x: {y: null}}
let values: List[Str] = ["hi"]
let list: ListInput = {x: values}
pure take(value: Input) -> Str { "ok" }
print take({x: 42})
pure make() -> Input { {x: 42} }
var changed: Input = {x: null}
changed = {x: 42}
type ListInner = {y: Str?}
type ListOuter = {x: List[ListInner]}
let nested_list: ListOuter = {x: [{y: 42}]}
