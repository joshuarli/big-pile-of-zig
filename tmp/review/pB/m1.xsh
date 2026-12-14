pure label(code: Int) -> Str {
  match code {
    1 => "one",
    2 => "two",
  }
}
print ${label(1)}
print ${label(3)}
