var entries: Map[Str, UInt] = {a: 1, b: 2}
assert entries.get("a")? == 1
entries["c"] = 0
entries["a"] *= 2
assert entries.get("a")? == 2
assert entries.get("c")? == 0
let pair: Map[Str, UInt] = {["x"]: 7, ["y"]: 8}
assert pair.get("x")? == 7
print "ok"
