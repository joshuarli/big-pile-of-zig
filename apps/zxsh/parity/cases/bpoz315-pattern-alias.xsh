pure label(value: Int) -> Str {
  match value {
    (7 | (8 | 9)) as lucky => f"lucky {lucky}",
    else => "plain",
  }
}

assert label(7) == "lucky 7"
assert label(9) == "lucky 9"
assert label(6) == "plain"
