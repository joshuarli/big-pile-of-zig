pure render(name, depth: Int) -> Str {
  if depth > 0 { return render(name, depth - 1) }
  if let found = name { found } else { "none" }
}
proc build(name, depth: Int) [error] {
  if depth > 0 { build(name, depth - 1) }
  if let found = name { assert found.byte_len() == 4 }
}
print render("text", 2)
print render(null, 2)
build("deep", 1)
print "built"
