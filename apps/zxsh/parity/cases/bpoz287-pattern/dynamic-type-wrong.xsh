let value = json.decode("[\"bad\", 2]")?
let selected = if let [count is Int,name is Str] = value { f"{count}:{name}" } else { "other" }
assert selected == "other"
print "ok"
