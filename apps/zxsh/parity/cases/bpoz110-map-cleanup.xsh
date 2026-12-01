let m: Map[Int] = {["x"]: 1}
proc number(m: Map[Int]) [error] -> Result[Int] {
  defer { print "outer" }
  defer { let quotient = 1 / 0 }
  return m.get("missing")?
}
print ${number(m) ?? 7}
