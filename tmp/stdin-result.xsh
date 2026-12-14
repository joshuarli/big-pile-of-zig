let result = io.stdin_bytes()
match result { Err(problem) => print $problem.message; Ok(data) => print "ok" }
