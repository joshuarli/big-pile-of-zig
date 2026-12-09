proc f() -> Int {
  let r = test.error_kind(Ok(7), "schema")
  let _ = r?
  return 1
}
print (f())
