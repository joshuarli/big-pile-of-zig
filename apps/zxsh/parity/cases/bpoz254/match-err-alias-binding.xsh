error E = Bad(code: Int) | Worse
proc f(n: Int) -> Result[Int, E] {
  if n < 0 { return Err(.Bad(code: n)) }
  Ok(n)
}
match f(-4) {
  Ok(v) => print $v
  Err(.Bad {code} as error) => {
    let again: E = error
    print f"{code} {again.message}"
  }
  Err(_) => print "other"
}
