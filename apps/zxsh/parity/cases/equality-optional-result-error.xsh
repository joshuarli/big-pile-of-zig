pure keep(value) { value }
let expected: Result[Int, Str] = Err("")
type Input = {x: Str?}
pure same(value) -> Bool { keep(Err(value.x)) == expected }
pure different(value) -> Bool { expected != keep(Err(value.x)) }
let absent: Input = {x: null}
let empty: Input = {x: ""}
let text: Input = {x: "value"}
assert ! same(absent) and different(absent)
assert keep(Err(absent.x)) != expected
assert expected == keep(Err(empty.x))
assert same(empty) and ! different(empty)
assert ! same(text) and different(text)
assert same({x: ""})
pure same_value(value) -> Bool { keep(Err(value)) == expected }
let maybe_empty: Str? = ""
let maybe_missing: Str? = null
assert same_value(maybe_empty)
assert ! same_value(maybe_missing)
