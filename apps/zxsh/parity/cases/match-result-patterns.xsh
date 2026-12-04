error F = A(n: Int) | B(n: Int)

pure f(x: Int) -> Result[Int, F] {
  return Err(.A(n: 1)) when x == 1
  return Err(.B(n: 2)) when x == 2
  Ok(x)
}

pure g(x: Int) -> Result[Int] {
  return Err(F.A(n: x)) when x > 6
  Ok(x)
}

proc captured(ok: Bool) [error] -> Result[Unit] {
  assert ok, "not ok"
}

for x in [0, 1, 2, 3] {
  let value = match f(x) {
    Err(F.A {n}) => n,
    Ok(0) => 100,
    Ok(k) if k > 2 => k + 20,
    else => 99,
  }
  print $value
}

for x in [0, 1, 7, 8] {
  match g(x) {
    Ok(0) => print "zero"
    Err(F.A {n: 7}) => print "seven"
    Err(F.A {n}) => print "other" $n
    Ok(_) => print "ok"
  }
}

for ok in [true, false] {
  match captured(ok) {
    Ok(_) => { print "passed" },
    Err(AssertionError.Failed {message}) => { print $message },
    else => { print "else" },
  }
}

let broad: Result[Unit, Error] = try { assert false, "broad" }
match broad {
  Err(F.A {n}) => print $n
  Err(AssertionError.Failed {message}) => print $message
  else => print "unexpected"
}

match f(2) {
  Err(F.A {n}) => print $n
  Err(F.B {n: 3}) => print "three"
}
