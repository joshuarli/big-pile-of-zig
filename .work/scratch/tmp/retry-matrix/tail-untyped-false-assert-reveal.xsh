proc untyped() -> Result[Int] { Err(error.failure("untyped")) }
let result = retry [0ms] { assert false; untyped() }
reveal_type(result)
