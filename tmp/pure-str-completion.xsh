pure value(failed: Bool) { return Err("bad") when failed; 7 }
let result: Result[Int, Str] = value(false)
if let Ok(v) = result { assert v == 7 } else { assert false }
