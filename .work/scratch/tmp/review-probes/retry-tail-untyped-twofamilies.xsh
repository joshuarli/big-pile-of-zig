error A = Failed(message: Str)
error B = Failed(message: Str)
proc a_failure() -> Result[Int, A] { Err(A.Failed(message: "a")) }
proc b_failure() -> Result[Int, B] { Err(B.Failed(message: "b")) }
proc untyped() -> Result[Int] { Err(error.failure("untyped")) }
let result = retry [] { let _ = a_failure()?; let _ = b_failure()?; untyped() }
