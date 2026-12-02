proc stamp() -> Result[Unit] {
  let moment = time.now()
  print $moment
}
proc apply(callback) { callback(); 1 }
proc bounded() [error] -> Result[Int] { apply(stamp)? }
bounded()?
