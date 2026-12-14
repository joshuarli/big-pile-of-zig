defer { print "top" }
cd (p"/") {
  defer { print "inner" }
  exit 3
}
