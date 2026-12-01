let m: Map[Int] = {["x"]: 1}
let result = m.get("missing")
print ${result ?? 7}
