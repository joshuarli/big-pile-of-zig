var m: Map[Int] = {}
m = {a: 1, ["a"]: 2}
print ${m.get("a")?}
