proc work() [io, error] -> Result[Unit] {
  defer { print "cleanup" }
  let result: Result[Unit] = try { assert false, "caught" }
  result?
}
work()?
