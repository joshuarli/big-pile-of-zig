let m: Map[Int] = {["x"]: 1}
proc number(m: Map[Int]) [error] -> Result[Int] { return m.get("x")? }
print ${number(m) ?? 7}
