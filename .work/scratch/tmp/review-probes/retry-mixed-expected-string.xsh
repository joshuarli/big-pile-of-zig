proc string_failure() -> Result[Int, Str] { Err("bad") }
let result: Result[Unit, Str] = retry [] { assert true; let _ = string_failure()? }
