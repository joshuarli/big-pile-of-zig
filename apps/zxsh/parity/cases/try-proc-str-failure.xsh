proc inner(reject: Bool) -> Result[Int, Str] {
  if reject { Err("failure") } else { Ok(1) }
}
proc propagates(reject: Bool) [error] -> Result[Int, Str] { return inner(reject)? }
proc catches(reject: Bool) [] -> Result[Int, Str] { try { propagates(reject)? } }
let outcome = catches(true)
match outcome {
  Err(error) => assert error == "failure"
  Ok(_) => assert false
}
let expected: Result[Int, Str] = Ok(1)
assert catches(false) == expected
