proc quit() { exit 7 }
proc bad() [io, error] -> Result[Int] {
  defer { print "last" }
  defer { quit() }
  fail "original"
}
bad()?
