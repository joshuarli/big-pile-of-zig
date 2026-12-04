error Stop = Bad(message: Str)

proc check(x: Int) [error] -> Result[Int] {
  return Err(Stop.Bad(message: "handled")) when x == 2
  Ok(x)
}

proc replaced(x: Int) [error] -> Result[Int] {
  let value = (match check(x) {
    Ok(v) => Ok(v)
    Err(_) => Err(Stop.Bad(message: "replacement"))
  })?
  value
}

proc nested(x: Int) [error] -> Result[Result[Unit]] {
  let _ = check(x)?
  Ok(Ok())
}

proc fallback(x: Int) [error] -> Result[Int] {
  nested(x) ?? Err(Stop.Bad(message: "nested replacement"))
  1
}

let one = replaced(1)?
print $one
match replaced(2) {
  Ok(_) => { print "unexpected" },
  Err(e) => { print $e.message },
}
match fallback(2) {
  Ok(v) => { print $v },
  Err(e) => print $e.message
}
match fallback(1) { Ok(v) => print $v; Err(_) => print "unexpected" }
let total = 1 + (match one {
  1 => 2
  else => 3
})
print $total
replaced(2)?
