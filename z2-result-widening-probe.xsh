type Row = {name: Str}
pure wrapped(flag: Bool) -> Result[Row] { if flag { Ok({name: "kept"}) } else { Err(error.failure("gone")) } }
pure widened(flag: Bool) -> Result[Row?] { return wrapped(flag) }
let local: Result[Row?] = wrapped(true)
let expected: Result[Row?] = Ok({name: "kept"})
assert local == expected
assert widened(true) == expected
assert widened(false) is Err(_)
