var items: Map[List[Str]] = { z: ["last"], a: ["first"] }
for {key, value} in items {
  items["z"] = ["changed"]
  items["b"] = ["new"]
  print $key ${value.join(separator: ",")}
}
print ${[entry.key for entry in items].join(separator: ",")}
