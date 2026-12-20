let handle = spawn run sleep 60 ?
defer handle.cancel(signal: "KILL", kill_after: 0ms)
let pid = handle.pid
time.sleep(100ms)
print $pid
print (fp"/proc/{pid}/stat".read_text()?)
print (fp"/proc/{pid}/task/{pid}/children".read_text()?)
