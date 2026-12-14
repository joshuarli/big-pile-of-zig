let h = spawn run /usr/bin/true ?
let _ = wait h ?
match wait h {
  Ok(_) => print "unexpected"
  Err(e) => print $e.message
}
