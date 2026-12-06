error E = Bad(code: Int) | Worse
proc f(n: Int) -> Result[Int, E] {
  if n < 0 { return Err(.Bad(code: n)) }
  if n == 0 { return Err(.Worse()) }
  Ok(n)
}
for n in [1, -2, 0] {
  match f(n) {
    Ok(v) => print $v
    Err(.Bad {code} as error) => print f"bad {code} {error.message}"
    Err(other) => print f"other {other.message}"
  }
}
