pure left(name, depth: Int) -> Str {
  if depth > 0 { return right(name, depth - 1) }
  if let found = name { f"left {found}" } else { "left none" }
}
pure right(name, depth: Int) -> Str {
  if depth > 0 { return left(name, depth - 1) }
  if let found = name { f"right {found}" } else { "right none" }
}
print left("a", 1)
print left(null, 2)
print right(13, 0)
print right(null, 3)
