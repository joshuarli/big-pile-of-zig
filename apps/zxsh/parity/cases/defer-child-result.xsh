proc child() [error] -> Result[Int] {
  if true { defer { assert false } }
  1
}
proc work() [io, error] -> Result[Unit] {
  defer { let result = child() ?? 7; print $result }
}
work()?
