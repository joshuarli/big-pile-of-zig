pure params(result: Result[MimeParse]) -> Map[Str] {
  if let Ok(parsed) = result {
    parsed.params
  } else {
    {}
  }
}
print (json.encode(params(mime.parse("text/plain; charset=utf-8"))))
print (json.encode(params(mime.parse("not a type"))))
