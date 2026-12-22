let h = spawn run /bin/sh -c "while ! test -e go; do sleep 0.01; done; sleep 0.2; kill -TERM \$PPID; sleep 3" ?
defer { print "cleanup" }
p"go".write("")?
match wait h {
  Ok(_) => print "ok"
  Err(e) => print $e.message
}
print "after"
