let first = run.status /usr/bin/false
let h = spawn run /bin/echo $? ?
let _ = wait h?
