proc work() {
  if false { defer { print "never" } }
  defer { print "registered" }
}
work()
