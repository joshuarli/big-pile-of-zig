pure replace(value, replacement) { var local = value; local = replacement; local }
let first: Result[Int, Str] = Err("first")
let second: Result[Str, Str] = Ok("different")
let _ = replace(first, second)
