proc fallback() -> Int {
  print "default"
  return 4
}
proc supplied() -> Int {
  print "supplied"
  return 8
}
proc choose(first: Int = fallback(), second: Int = fallback()) {
  print $first $second
}
choose(second: supplied())
choose(1, 2)
