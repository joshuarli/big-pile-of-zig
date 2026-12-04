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
pure consume(value: Record) -> Int { let _ = value; 9 }
pure guarded(value, flag) -> Int { if flag != null { consume(value.inner) } else { 0 } }
assert guarded({inner: {}}, null) == 0
assert guarded({inner: {}}, "present") == 9
pure add_when_present(value, flag) -> Int { if flag != null { value + 1 } else { 0 } }
assert add_when_present("unused", null) == 0
assert add_when_present(3, "present") == 4
pure selected_value(value) { if value != null { value.x } else { "fallback" } }
assert selected_value(null) == "fallback"
assert selected_value({x: "found"}) == "found"
