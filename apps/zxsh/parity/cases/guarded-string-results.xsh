let missing: Str? = null
let decimal: Str? = "42"
let invalid: Str? = "abc"
let absent = missing?.parse_int()
let number = decimal?.parse_int()
let failure = invalid?.parse_uint()
assert (absent ?? Ok(13))? == 13
assert (number ?? Ok(0))? == 42
assert (failure ?? Ok(0)) is Err(_)
