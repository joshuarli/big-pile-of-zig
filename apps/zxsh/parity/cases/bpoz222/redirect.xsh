let h = spawn run /bin/echo hello > log ?
let _ = wait h?
print (p"log".exists()?)
