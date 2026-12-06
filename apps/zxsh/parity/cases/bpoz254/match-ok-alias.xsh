error E = Bad(code: Int)
proc f(n: Int) -> Result[Int, E] {
  if n < 0 { return Err(.Bad(code: n)) }
  Ok(n)
}
for n in [3, 4, -1] {
  match f(n) {
    Ok(3 as three) => print f"three {three}"
    Ok(v) => print f"v {v}"
    Err(e) => print $e.message
  }
}
