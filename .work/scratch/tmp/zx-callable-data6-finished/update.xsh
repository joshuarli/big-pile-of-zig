pure first(value: Int) -> Int { value + 1 }
pure second(value: Str) -> Str { value }
let table = map.empty().set("run", first)
let updated = table.set("run", second)
print ${updated.keys()}
