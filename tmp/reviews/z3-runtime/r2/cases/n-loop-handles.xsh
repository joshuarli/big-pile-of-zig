var pids: List[Int] = []
for i in [1, 2] {
  let h = spawn run /bin/sleep 2 ?
  pids += [h.pid]
}
print (process.kill(pids[0], signal: "0") is Ok(_)) (process.kill(pids[1], signal: "0") is Ok(_))
