pure selected(value) -> Bool { if value != null { value.x == "hi" } else { false } }
print "before"
let _ = selected({x: 7})
