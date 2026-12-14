error E = Missing(code: Int)
pure g() -> Result[Int, E] { Err(.Missing(code: 1)) }
pure f() { let x = g()?; x + 1 }
let r = f()
match r {
  Ok(v) => print $v
  Err(.Missing {code}) => print $code
}
