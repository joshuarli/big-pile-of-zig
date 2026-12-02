error Failure = Missing | WithCode(code: Int)
let missing: Result[Int, Failure] = Err(Failure.Missing())
let other: Result[Int, Failure] = Err(Failure.WithCode(2))
let repeated: Result[Int, Failure] = Err(Failure.Missing())
assert missing == repeated
assert missing != other
assert [missing] == [repeated]
