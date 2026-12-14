let problem = p"missing-file".is_dir()
match problem { Err(e) => print $e.message; else => print "present" }
