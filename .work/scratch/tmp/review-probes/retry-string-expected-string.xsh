proc string_failure() -> Result[Int, Str] { Err("bad") }
let result: Result[Unit, Str] = retry [] { let _ = string_failure()? }
