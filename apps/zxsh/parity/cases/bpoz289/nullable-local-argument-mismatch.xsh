pure apply(value: Int?) -> Int {
  value ?? 0
}

pure parse(spec: Str) -> Int {
  var value = null
  value = spec
  value = null
  apply(value)
}

print (parse("a"))
