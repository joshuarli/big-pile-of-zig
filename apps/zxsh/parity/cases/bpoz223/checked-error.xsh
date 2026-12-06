error ChildError = Owned(child: ProcessHandle)

var pid = 0
let direct: Result[Unit] = try {
  let child = spawn run /bin/sleep 30 ?
  pid = child.pid
  if true { Err(ChildError.Owned(child: child))? }
}
print (direct is Err(_)) (process.kill(pid, signal: "0") is Ok(_))
