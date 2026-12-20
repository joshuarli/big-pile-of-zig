pure keep(value, allow: Bool) { assert allow; Ok(value) }
assert keep(7, true)? == 7
assert keep("rejected", false) is Err(_)
