pure measure(items) { items.len() }
let counts: Map[Str, Int] = map.empty()
print ${measure(counts)}
let names: Set[Str] = set.empty()
print ${measure(names)} ${measure(set.from(["a"]))}
print ${names.len()}
