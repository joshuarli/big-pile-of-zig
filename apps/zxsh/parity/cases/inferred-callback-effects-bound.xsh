proc stamp() -> Result[Unit] {
  let moment = time.now()
  print $moment
}
proc apply(callback) [error] { callback(); 1 }
apply(stamp)?
