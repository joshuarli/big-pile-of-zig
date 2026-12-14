proc f(x: Int) -> Result[Int] {
  guard x > 0 else { print "neg" }
  Ok(x)
}
print ${f(1)?}
