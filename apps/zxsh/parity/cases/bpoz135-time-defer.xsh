proc finish(value) {
  defer { let _ = time.now(); print "cleanup" }
  value
}
let value = finish(42)?
print $value
