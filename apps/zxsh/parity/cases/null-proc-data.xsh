pure missing() { null }
pure values() { {raw: null, items: [null], outcome: Ok(null)} }
proc one() { null }
proc many() { values() }
let exact: Null = one()?
let optional: Str? = missing()
let found = many()?
assert exact == null and optional == null
assert found.raw == null and found.items == [null] and found.outcome == Ok(null)
assert found == values()
