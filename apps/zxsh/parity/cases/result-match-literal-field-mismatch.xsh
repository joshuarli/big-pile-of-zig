error LookupError = Bad(code: Int)
pure classify(value: Result[Int, LookupError]) -> Bool {
  match value {
    Err(LookupError.Bad {code: "missing"}) => true
    else => false
  }
}
