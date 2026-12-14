pure f() {
  var inferred = null
  let _ = inferred ?? 4
  let wrong: Bool = "not a boolean"
  wrong
}
print f()
