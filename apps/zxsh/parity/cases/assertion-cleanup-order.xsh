let condition = false
let captured = try {
  defer { assert condition, "cleanup failure" }
  assert condition, "primary assertion"
}
