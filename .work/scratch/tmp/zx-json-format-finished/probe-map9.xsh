pure desired(flag: Bool, original: Map[Str, Any]) -> Map[Str, Any] {
  var output = original
  let tags = ["one"]
  output = if flag { original } else { {tags} }
  output
}
assert desired(false, {}).len() == 1
