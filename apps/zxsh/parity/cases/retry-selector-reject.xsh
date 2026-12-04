error OtherError = Failed(message: Str)
let result: Result[Unit, AssertionError] = retry [] on (OtherError) { assert false, "condition" }
