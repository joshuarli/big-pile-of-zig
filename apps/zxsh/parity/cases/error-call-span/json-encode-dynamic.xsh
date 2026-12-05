proc f(value: Any) -> Int {
  let r = json.encode(value)
  let _ = r?
  return 1
}
print (f(b"bytes"))
