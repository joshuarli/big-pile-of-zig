let m: Map[Str] = {a: "x"}
for k in m.keys() { print "$k ${m.get(k) ?? ""}" }
