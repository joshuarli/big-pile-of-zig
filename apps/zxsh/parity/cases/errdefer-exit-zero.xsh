proc leave(status: Int) {
  errdefer { print "function errdefer" }
  defer { print "function defer" }
  {
    errdefer { print "block errdefer" }
    exit status
  }
}
errdefer { print "script errdefer" }
defer { print "script defer" }
leave(0)
