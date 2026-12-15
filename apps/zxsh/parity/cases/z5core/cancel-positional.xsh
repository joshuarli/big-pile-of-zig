let first = spawn run sleep 30 ?
first.cancel("TERM", kill_after: 1s)?
first.cancel("TERM")?
print "first cancelled"
let second = spawn run sleep 30 ?
second.cancel("KILL")?
print "second cancelled"
let third = spawn run sleep 30 ?
third.cancel("INT", 2s)?
print "third cancelled"
