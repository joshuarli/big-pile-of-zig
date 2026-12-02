error Failure = Missing()
let missing: Result[Int, Failure] = Err(Failure.Missing())
assert missing is Err(Failure.Missing)
