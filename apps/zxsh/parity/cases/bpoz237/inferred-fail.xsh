proc choose(value: Bool) [error] {
  match value {
    true => 7
    false => fail "invalid"
  }
}
print ${choose(true)?}
