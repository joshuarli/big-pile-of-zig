var current = "before"
on TERM [io] { print $current }
current = "after"
process.kill(process.current_pid()?, "TERM")?
