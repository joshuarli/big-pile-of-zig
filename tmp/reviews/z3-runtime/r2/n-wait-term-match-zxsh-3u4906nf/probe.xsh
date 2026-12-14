let h = spawn run /bin/sleep 3 ?
p"ready".write("")?
match wait h {
  Ok(_) => print "ok"
  Err(e) => print $e.message
}
print "after"
