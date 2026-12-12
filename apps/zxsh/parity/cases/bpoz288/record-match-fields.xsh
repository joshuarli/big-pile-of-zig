nominal type Package = {id: Str, version: Str}
pure classify(pkg: Package) -> Str {
  match pkg {
    {id: "a", ..} => "same-id",
    else => "other",
  }
}
print ${classify(Package(id: "a", version: "2"))}
print ${classify(Package(id: "b", version: "1"))}
