type Member = {key: Str, value: Any}
type Object = {members: List[Member]}
pure classify(value: Any) -> Str {
  match value {
    _ is Null => "null"
    items is List[Any] => "array"
    node is Object => [entry.key for entry in node.members].join(",")
    else => "other"
  }
}
print classify(null)
print classify(["a"])
print classify({members: [{key: "a", value: false}]})
print classify(json.decode("{\"members\":[{\"value\":2,\"key\":\"b\"}],\"extra\":true}")?)
print classify(json.decode("{\"members\":[{\"value\":1,\"key\":\"ok\"},{\"value\":2,\"key\":false}]}")?)
print classify(json.decode("{\"members\":[{\"key\":\"missing\"}]}")?)
print classify(json.decode("{\"members\":{}}")?)
print classify(json.decode("{\"other\":[]}")?)
