let h = spawn true
let a = wait h?
let b = wait h
match b { Ok(s) => print "ok2"; Err(e) => print $e.message }
