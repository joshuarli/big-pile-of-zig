error F = A(n: Int)
pure f() -> Result[Int, F] { Ok(1) }
let v = match f() {
  Err(F.A {n}) => n
  Ok(k) => k
}
print $v
