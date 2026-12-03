let good: Result[Int] = Ok(4)
let value = match good { Ok(payload) => { let offset = 2; payload + offset }, Err(_) => 0, }
assert value == 6
let bad: Result[Int] = Err(error.failure("missing"))
let message = match bad { Err(failure) => failure.message; Ok(_) => "wrong" }
assert message == "missing"
let unit: Result[Unit] = Ok()
assert match unit { Ok(unit_value) => true, Err(_) => false }
let optional = match good { Err(_) => null, Ok(payload) => payload }
assert (optional ?? 0) == 4
let typed: Result[Int, Str] = match good { Err(_) => Err("reason"), Ok(payload) => Ok(payload) }
assert match typed { Ok(payload) => payload == 4, Err(_) => false }
pure inferred(input) { {answer: match input { Err(_) => 0, Ok(payload) => payload }} }
assert inferred(good).answer == 4
