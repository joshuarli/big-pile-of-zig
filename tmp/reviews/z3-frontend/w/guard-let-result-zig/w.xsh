proc g() -> Result[Int] { fail "x" }
proc f() -> Int {
  guard let y = g() else { return 7 }
  y
}
print ${f()}
