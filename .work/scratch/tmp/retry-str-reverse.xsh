proc untyped() -> Result[Int] { Err(error.failure("untyped")) }
proc string_fail() -> Result[Int, Str] { Err("bad") }
let result = retry [] {
  let _ = string_fail()?
  let _ = untyped()?
}
