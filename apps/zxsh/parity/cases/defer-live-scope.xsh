proc work() {
  var value = "old"
  defer { print $value }
  defer { print "last" }
  value = "new"
  if true { defer { print "inner" }; print "body" }
  print "returning"
}
work()
