let m: Map[Int] = {["x"]: 1}
proc lookup(m: Map[Int]) [error] -> Result[Int] { return m.get("missing")? }
proc number(m: Map[Int]) [error] -> Result[Int] { return lookup(m)? }
print ${number(m) ?? 7}
