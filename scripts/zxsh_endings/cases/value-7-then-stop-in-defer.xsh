# 7 [d|x]
defer { print "d" }
defer { process.kill(process.current_pid()?, signal: "TERM")?
 }
print "x"
7
