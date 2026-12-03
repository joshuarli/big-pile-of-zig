pure byte_count(value: Bytes) -> Int { value.len() }
pure text_count(value: Str) -> Int { value.byte_len() }
pure paths(values) -> Result[List[Path]] {
  let _ = byte_count(values[0])
  let _ = text_count(values[1])
  [item as Path for item in values]
}
let _ = paths([b"one", b"two"])
