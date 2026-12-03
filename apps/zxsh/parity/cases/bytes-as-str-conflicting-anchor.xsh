pure text_length(value: Str) -> Int { value.byte_len() }
pure bad(value) -> Result[Str] {
  let text = value[0..1] as Str
  let _ = text_length(value)
  text
}
