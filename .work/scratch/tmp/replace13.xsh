pure refusal(data: Any, token: Str) -> Str {
  let message = data.require(Str) ?? ""
  let redacted = if token == "" { message } else { message.replace(token, with: "[redacted]") }
  redacted
}
assert refusal("abc", "b") == "a[redacted]c"
