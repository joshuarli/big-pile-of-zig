on TERM [error] { Err(error.failure("from hook")) }
defer { print "outer" }
process.kill(process.current_pid()?, "TERM")?
