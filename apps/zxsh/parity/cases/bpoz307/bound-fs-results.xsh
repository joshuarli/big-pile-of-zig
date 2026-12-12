let _ = p"no/such/dir".mkdir(parents: false)
print "after"
var r = p"no/such".write(b"x", 0o644)
if r is Ok(_) { print "ok1" } else { print "err1" }
r = p"zz".write(b"x", 0o644)
if r is Ok(_) { print "ok2" } else { print "err2" }
let m: Result[Unit] = p"no/x".mkdir(parents: false)
if m is Err(_) { print "err3" }
let n = p"no/y".mkdir(parents: false)
print "end"
