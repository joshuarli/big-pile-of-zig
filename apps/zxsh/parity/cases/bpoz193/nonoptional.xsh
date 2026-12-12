pure required(input: Str?) -> Bytes {
  let value: Bytes = if let s = input { bytes.from_text(s) } else { null }
  value
}
