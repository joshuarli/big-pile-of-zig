proc bad() [error] -> Result[Unit, Str] { Err("from hook") }
on TERM [error] { bad()? }
defer { print "outer" }
process.kill(process.current_pid()?, "TERM")?
