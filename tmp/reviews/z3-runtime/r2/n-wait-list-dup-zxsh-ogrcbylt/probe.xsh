let h = spawn run /bin/sh -c "exit 4" ?
match wait [h, h] {
  Ok(_) => print "ok"
  Err(e) => print $e.message
}
