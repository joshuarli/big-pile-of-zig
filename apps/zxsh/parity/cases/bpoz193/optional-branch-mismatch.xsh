pure rejected(input: Str?) -> Bool {
  let value: Bytes? = if let s = input { 1 } else { null }
  value == null
}
