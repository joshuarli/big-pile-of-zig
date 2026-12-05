proc start() [process, error] -> Int {
  let h = spawn run sleep 30 ?
  h.pid
}
let pid = start()
print "${process.list()? |> any .pid == pid}"
test.error_kind(process.kill(pid, signal: "0"), "process-missing")
