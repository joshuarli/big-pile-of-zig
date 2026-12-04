error Failure = Bad
type Row = {value: Int}

pure integer(failed: Bool) { return Err(Failure.Bad()) when failed; 7 }
pure text(failed: Bool) { return "kept" unless failed; Err(Failure.Bad()) }
pure row(failed: Bool) { return Err(Failure.Bad()) when failed; {value: 7} }
let a: Result[Int, Failure] = integer(false)
let b: Result[Str, Failure] = text(false)
let c: Result[Row, Failure] = row(false)
assert a == Ok(7)
assert b == Ok("kept")
assert c == Ok({value: 7})
assert integer(true) is Err(_)
assert text(true) is Err(_)
assert row(true) is Err(_)
error Detail = Bad(message: Str)
pure detailed(failed: Bool) { return Err(Detail.Bad(message: "detail")) when failed; 42 }
if let Err(value) = detailed(true) { assert value.message == "detail" } else { assert false }
