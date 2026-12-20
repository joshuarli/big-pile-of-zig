error A = Failed(message: Str)
proc a_failure() -> Result[Int, A] { Err(A.Failed(message: "a")) }
proc untyped() -> Result[Int] { Err(error.failure("untyped")) }
let result = retry [] { let _ = a_failure()?; untyped() }
