proc work() {
  defer { print "first"; exit 4 }
  defer { print "second"; exit 5 }
  exit 3
}
work()
