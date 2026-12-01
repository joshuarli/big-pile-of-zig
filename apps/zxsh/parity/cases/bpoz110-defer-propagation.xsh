proc cleanup() [error] -> Result[Unit] { fail "cleanup" }

proc work(primary: Bool) [error] -> Result[Int] {
  defer { cleanup()? }
  defer { print "last cleanup" }
  if primary { fail "primary" }
  1
}

let primary = work(true)
match primary {
  Err(_) => print "primary error preserved"
  Ok(value) => print $value
}
let cleanup_only = work(false)
match cleanup_only {
  Err(_) => print "cleanup error returned"
  Ok(value) => print $value
}
