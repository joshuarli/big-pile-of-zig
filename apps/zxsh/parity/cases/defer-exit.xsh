proc quit() { exit 7 }
proc work() {
  defer { print "remaining" }
  defer { quit() }
  print "body"
}
work()
