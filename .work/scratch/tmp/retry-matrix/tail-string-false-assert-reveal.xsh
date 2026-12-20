proc string_failure() -> Result[Int, Str] { Err("bad") }
let result = retry [0ms] { assert false; string_failure() }
reveal_type(result)
