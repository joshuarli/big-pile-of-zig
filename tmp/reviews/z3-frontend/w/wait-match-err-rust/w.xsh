let h = spawn run true
match wait h { Ok(s) => print "ok"; Err(e) => print "err" }
