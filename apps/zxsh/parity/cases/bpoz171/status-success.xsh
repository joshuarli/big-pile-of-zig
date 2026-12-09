let s = run.status true
print "${s.ok} ${s.exited_with(0)}"
if s { print "condition" }
