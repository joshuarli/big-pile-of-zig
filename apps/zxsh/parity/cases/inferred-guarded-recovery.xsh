error Lookup = Missing
type Row = {name: Str}
type OptionalField = {name: Str?}
pure caught(value) { try { value?.name } }
let present: Row? = {name: "kept"}
let absent: Row? = null
let empty_field: OptionalField? = {name: null}
assert caught(present) == Ok("kept")
assert caught(absent) == Ok(null)
assert caught(empty_field) == Ok(null)
let success: Result[Row, Str] = Ok({name: "ok"})
let failure: Result[Row, Str] = Err("kept")
let domain_failure: Result[Row, Lookup] = Err(Lookup.Missing())
let expected_success: Result[Str, Str] = Ok("ok")
let expected_failure: Result[Str, Str] = Err("kept")
let expected_domain: Result[Str, Lookup] = Err(Lookup.Missing())
let ordinary: Result[Row] = Ok({name: "kept"})
let expected_ordinary: Result[Str] = Ok("kept")
assert caught(success) == expected_success
assert caught(failure) == expected_failure
assert caught(domain_failure) == expected_domain
assert caught(ordinary) == expected_ordinary
