nominal type Package = {name: Str}
let m: Map[Package] = {["k"]: Package("a")}
print ${m.get("k")?.name}
