proc parsed(value: Str) [error] -> Int {
  ctx "inner" { value.parse_int()? }
}
let failed: Result[Int] = try { parsed("bad") }
failed?
