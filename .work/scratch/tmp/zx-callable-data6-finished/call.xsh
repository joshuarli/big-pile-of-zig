pure first(value: Int) -> Int { value + 1 }
let table = map.empty().set("run", first)
let selected = table.get("run")?
print ${selected("text")}
