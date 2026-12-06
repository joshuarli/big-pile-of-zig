proc bad() [error] -> Result[Unit] { Err(error.failure("from hook")) }
on TERM [error] { bad()? }
defer { print "outer" }
process.kill(process.current_pid()?, "TERM")?
