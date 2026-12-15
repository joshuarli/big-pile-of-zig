pure describe(value: Result[Int]) -> Str {
  match value {
    Ok(number) => f"ok {number}"
    Err(problem) => problem.message
  }
}

pure parse(value: Str) -> Result[UInt] {
  Ok(value as UInt)
}

assert describe(try { parse("42")? }) == "ok 42"
assert describe(try { "-4" as UInt }) == describe("-4".parse_uint())
assert describe(try { -4 as UInt }) == describe((-4).require(UInt))
let number = 7
let unsigned: UInt = try { number as UInt } ?? 0
assert unsigned == 7
