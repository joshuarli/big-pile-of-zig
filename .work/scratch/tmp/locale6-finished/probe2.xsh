pure f(xs: List[Str]) -> Str {
  let next = if xs.len() > 0 { xs[0] } else { null }
  if ! xs.is_empty() and next != null {
    return f"{next}"
  }
  ""
}
assert f(["a"]) == "a"
