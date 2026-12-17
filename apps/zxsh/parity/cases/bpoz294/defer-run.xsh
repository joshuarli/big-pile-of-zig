proc plain() [process] {
  defer run false
  defer run sh -c "printf 'cleanup-plain\n'"
  print "body-plain"
}

proc propagated() [process, error] -> Result[Unit] {
  defer run false ?
  defer run sh -c "printf 'cleanup-propagated\n'"
  print "body-propagated"
}

proc redirect_failure() [process, error] -> Result[Unit] {
  defer run true > /nonexistent-bpoz294-dir/out
  print "body-redirect"
}

plain()
let first = propagated()
match first {
  Ok(_) => { print "ok" }
  Err(_) => { print "err" }
}
let second = redirect_failure()
match second {
  Ok(_) => { print "ok" }
  Err(_) => { print "err" }
}
