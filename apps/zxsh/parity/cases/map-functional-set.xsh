let ints = map.empty().set(2, "original")
let changed = ints.set(2, "updated").set(1, "first")
print ${ints.get(2)?} ${changed.get(2)?} ${changed.get(1)?}
let opaque: Map[List[Str]] = map.empty().set("empty", [])
print ${opaque.get("empty")?.len()}
