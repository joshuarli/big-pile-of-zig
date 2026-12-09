pure field_predicate(value: Str) -> Bool { value == "present" }
let fields = {contains: field_predicate, has: field_predicate}
assert fields.contains.call("present") == true
assert fields.has.call("absent") == false
print "done"
