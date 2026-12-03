let absent: Any = null
let value: Null = absent.require()?
assert value == null
let checked = absent.require(Null)
let exact: Null = checked?
assert exact == null

let text: Any = "not null"
test.error_kind(text.require(Null), "schema")
print "checked"
