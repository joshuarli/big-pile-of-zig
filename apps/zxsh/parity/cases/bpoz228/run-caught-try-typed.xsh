let r: Result[Unit, ProcessError] = try { run false }
match r { Err(f) => print $f.message; Ok(_) => print "ok" }
