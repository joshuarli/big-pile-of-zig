let m: Map[Int] = {["x"]: 1}
let value = m.get("missing")?
print $value
