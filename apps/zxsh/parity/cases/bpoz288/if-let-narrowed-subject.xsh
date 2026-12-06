pure show(label: Str?) -> Str {
  if label != null {
    if let text = label {
      return text
    }
  }
  "none"
}
print show("a")
