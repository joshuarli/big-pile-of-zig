error Failure = Missing
pure replace(value, replacement) { var local = value; local = replacement; local }
pure relay(value) { replace(Ok(5), value) }
let fixed: Result[Int, Failure] = Err(Failure.Missing())
let direct = replace(Ok(1), fixed)
let named = replace(replacement: fixed, value: Ok(2))
let nested = replace(replace(Ok(3), Ok(4)), fixed)
let forwarded = relay(fixed)
let all: List[Result[Int, Failure]] = [direct, named, nested, forwarded]
assert all == [fixed, fixed, fixed, fixed]
