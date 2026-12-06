proc f(n: Int) -> Result[Bool] {
  if n < 0 { run false }
  Ok(n > 0)
}
for n in [-1, 0, 1] {
  match f(n) {
    Ok(true) => print "yes"
    Ok(false) => print "no"
    Err(_) => print "err"
  }
}
for n in [-1, 0, 1] {
  match f(n) {
    Ok(true) => {}
    Ok(false) => {
      print "false"
    }
    Err(_) => print "err"
  }
}
proc g(n: Int) -> Result[Int?] {
  if n < 0 { run false }
  if n == 0 { return Ok(null) }
  Ok(n)
}
for n in [-1, 0, 1, 2] {
  match g(n) {
    Ok(null) => print "null"
    Ok(1) => print "one"
    Ok(other) => print ${other ?? 0}
    Err(_) => print "err"
  }
}
