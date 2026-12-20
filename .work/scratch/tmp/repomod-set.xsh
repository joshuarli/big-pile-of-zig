var kinds: Map[Str, Set[Str]] = {}
for kind in ["read", "write", "read"] {
  kinds = kinds.set("name", (kinds.get("name") ?? set.empty()).add(kind))
}
print ((kinds.get("name") ?? set.empty()).len())
