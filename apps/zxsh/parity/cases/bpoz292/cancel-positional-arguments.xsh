let child = spawn run /usr/bin/true ?
let _ = wait child?
child.cancel("TERM")?
let second = spawn run /usr/bin/true ?
let _ = wait second?
second.cancel("TERM", kill_after: 0ms)?
let third = spawn run /usr/bin/true ?
let _ = wait third?
third.cancel("TERM", 0ms)?
print "ok"
