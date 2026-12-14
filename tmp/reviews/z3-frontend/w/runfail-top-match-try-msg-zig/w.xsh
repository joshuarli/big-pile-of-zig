let r: Result[Unit] = try { run false }
match r { Ok(_) => print "ok"; Err(e) => print $e.message }
