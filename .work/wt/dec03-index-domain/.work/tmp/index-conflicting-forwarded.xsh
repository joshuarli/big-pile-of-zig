pure byte_count(value: Bytes) -> Int { value.len() }
pure text_count(value: Str) -> Int { value.byte_len() }
pure bytes_at(values) -> Int { byte_count(values[0]) }
pure text_at(values) -> Int { text_count(values[1]) }
pure paths(values) -> Result[List[Path]] {
  let _ = bytes_at(values)
  let _ = text_at(values)
  [item as Path for item in values]
}
let _ = paths([b"one", b"two"])
