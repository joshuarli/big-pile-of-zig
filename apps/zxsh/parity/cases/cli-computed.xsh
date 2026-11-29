proc fallback() -> Int {
  print "computed"
  return 8
}
print "initialized"
cli main(count: Int = fallback()) {
  print $count
}
