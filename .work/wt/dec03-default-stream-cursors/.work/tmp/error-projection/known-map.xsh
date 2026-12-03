pure holder(entries: Map[Str, Int], label) { {entries, label} }
let chosen = holder(map.empty(), "ready")
print ${chosen.entries.len()} $chosen.label
