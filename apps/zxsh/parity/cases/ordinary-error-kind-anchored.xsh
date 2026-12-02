pure consume(value: Error) -> Str { value.message }
pure removed(value) -> Str {
  let kind = value.kind
  let _ = consume(value)
  kind
}
