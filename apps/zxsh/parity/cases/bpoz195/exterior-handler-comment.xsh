proc bad() [] {
  guard let value = Ok(1) else |failure| # keep this comment
  { return }
  print $value
}
