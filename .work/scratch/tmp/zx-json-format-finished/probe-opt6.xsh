pure key(name: Str, file: Str?, job: Str?) -> Result[Str] {
  json.encode([name, file, job])
}
assert key("v", null, "foo")? == "[\"v\",null,\"foo\"]"
