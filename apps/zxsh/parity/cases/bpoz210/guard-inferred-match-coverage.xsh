pure classify() {
  match ctx "m" {
    guard false else { return 7 }
    [1, 2]
  } {
    [head, ..rest] => head
  }
}
print ${classify()}
