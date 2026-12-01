proc bad() -> Result[Int] { fail "failed" }
proc work() -> Result[Int] {
  defer { print "closed" }
  bad()?
}
work()?
