let h = spawn run --timeout=40ms /bin/sleep 0.4 ?
let status = wait h?
print (status.shell_code()?)
