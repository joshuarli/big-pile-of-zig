pure selected(value) -> Bool { if value != null { value.x == "hi" } else { false } }
type Input = {x: Str?}
let absent: Input? = null
let nullable: Input? = {x: null}
let matching: Input? = {x: "hi"}
assert !selected(absent)
assert !selected(nullable)
assert selected(matching)
assert !selected(null)
assert selected({x: "hi"})
