proc check() {
  match 1 {
    1 => true
    else => false
  }
}
let value = check()?
print $value
