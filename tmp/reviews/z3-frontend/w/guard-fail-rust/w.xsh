proc f(x: Int) -> Result[Int] {
  guard x > 0 else { fail "neg" }
  Ok(x)
}
print ${f(2)?}
print ${f(-2)?}
