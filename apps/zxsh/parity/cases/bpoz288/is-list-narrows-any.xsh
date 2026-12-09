pure dyn() -> Any {
  [1, 2]
}
pure words() -> Any {
  ["a", "b"]
}
let value = dyn()
if value is List[Int] {
  print "${value[0] + value[1]} ${value.len()}"
  for item in value {
    print "${item * 10}"
  }
}
if value is List[Str] {
  print "strs"
} else {
  print "not strs"
}
let w = words()
if w is List[Str] {
  print w[1].upper()
}
