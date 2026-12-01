proc work() [io, error] -> Result[Unit] {
  defer { print "remaining" }
  defer { assert false }
}
work()?
