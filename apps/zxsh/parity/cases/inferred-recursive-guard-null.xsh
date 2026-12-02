pure render(name, depth: Int) -> Str {
  if depth > 0 { return render(name, depth - 1) }
  if let found = name { f"got {found}" } else { "none" }
}
print render("text", 2)
print render(null, 1)
print render(5, 1)
