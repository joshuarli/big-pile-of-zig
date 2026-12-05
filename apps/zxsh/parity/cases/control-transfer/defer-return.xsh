proc bad() [] {
  defer { return }
  print "body"
}
bad()
