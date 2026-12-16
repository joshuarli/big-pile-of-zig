proc build(more: List[Str]) [] -> List[Str] {
  var lines: List[Str] = []
  lines = lines.push("a").push("b")
  lines = lines.push("c").extend(more)
  lines = lines.extend(more).extend(more)
  var index: Map[List[Str]] = {}
  index = index.push("key", "value")
  print ${index.len()}
  lines
}
