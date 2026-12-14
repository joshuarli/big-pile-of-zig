let h = spawn sleep 0
match wait h { Ok(s) => print "ok"; Err(e) => print "err" }
