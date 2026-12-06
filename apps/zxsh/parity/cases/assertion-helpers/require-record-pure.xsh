pure field_predicate(value: Str) -> Bool { value == "present" }
let fields = {contains: field_predicate}
let erased: Any = fields
let checked = erased.require(Record)?
let contains = checked.get("contains")?.require(Pure)?
assert contains.call("present").require(Bool)? == true
print "done"
