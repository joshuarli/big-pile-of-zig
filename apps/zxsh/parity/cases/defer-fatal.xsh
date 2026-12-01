proc work() [io, error] -> Result[Unit] {
  defer { eprint "cleanup" }
  assert false
}
work()?
