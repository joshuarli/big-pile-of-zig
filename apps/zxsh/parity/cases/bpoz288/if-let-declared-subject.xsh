pure show(label: Str) -> Str {
  if let text = label {
    return text
  }
  "none"
}
print show("a")
