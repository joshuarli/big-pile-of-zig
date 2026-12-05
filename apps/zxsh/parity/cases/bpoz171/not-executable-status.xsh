p"plain".write("data")?
let s = run.status ./plain
print ${s.ok} ${s.exited()} ${s.signaled()}
