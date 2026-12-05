defer { print "outer" }
process.kill(process.current_pid()?, "TERM")?
on TERM [io, process] { print "late"; exit 143 }
