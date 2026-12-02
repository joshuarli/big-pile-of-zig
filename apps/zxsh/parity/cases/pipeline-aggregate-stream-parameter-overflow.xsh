pure total(source) { source |> sum() }
stream values() {
  defer { print "closed" }
  yield 9223372036854775807
  yield 1
  print "pulled too far"
  yield 2
}
let _ = total(values())
