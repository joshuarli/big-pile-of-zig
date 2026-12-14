let r: Result[Unit] = cd (p"/nonexistent") { print "in" }
match r { Ok(_) => print "ok"; Err(e) => print $e.message }
