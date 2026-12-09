let h = spawn run.status /bin/echo hello > log ?
let st = wait h?
print (p"log".exists()?)
