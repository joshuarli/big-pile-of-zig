let base: Map[List[Str]] = {first: ["original"]}
let changed = base.push("first", "next").push("second", "added")
let removed = changed.remove("first").remove("missing")
assert base["first"] == ["original"]
assert changed["first"] == ["original", "next"]
assert removed.keys() == ["second"]
print ${removed["second"][0]}
