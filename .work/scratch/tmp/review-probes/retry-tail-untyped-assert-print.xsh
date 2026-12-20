proc untyped() -> Result[Int] { Err(error.failure("untyped")) }
let result = retry [] { assert true; untyped() }

print $result
