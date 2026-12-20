pure lower_key(text: Str) -> Str { text }
pure names(items: List[Str]) -> Result[List[Str]] {
  let found = try {
    let rows = [name for name in items if name != ""] |> sort-by(lower_key) |> collect()
    rows
  }
  found
}
assert names(["b", "", "a"])? == ["a", "b"]
