# Origin: BPOZ-258, XSH 2c92eebef tests/xsh/resource-ownership.xsh:456-476 and 557-578: worker teardown stops the children and closes the roots a multi-worker par-map callback returns.
let results = [1, 2] |> par-map(jobs: 2) { |_|
  let root = fs.tempdir()?
  let root_path = root.host_path()?
  let child = spawn run sleep 30 ?
  {root, root_path, child}
}
for result in results {
  print (result.root_path.exists()?)
  let r = match result.root.exists(p".") { Ok(_) => "ok", Err(e) => e.message }
  print $r
  print (process.list()? |> any .pid == result.child.pid)
  let c = match result.child.cancel(signal: "TERM", kill_after: 0ms) { Ok(_) => "ok", Err(e) => e.message }
  print $c
  # A worker numbers its own handles, so a job gets 1, or 2 when one worker took both jobs.
  let w = match wait result.child {
    Ok(_) => "ok"
    Err(e) => e.message.replace("process handle 1 ", with: "process handle N ").replace("process handle 2 ", with: "process handle N ")
  }
  print $w
}
let grouped = [1, 2] |> par-map(jobs: 2) { |_|
  let child = spawn run sleep 30 ?
  [{key: f"{child.pid}", value: 1}]
} |> flat-map { |rows| rows } |> reduce-by(sum: true) { |row|
  {key: row.key, value: row.value}
}
print $grouped.len()
for key in grouped.keys() {
  let pid = key as Int
  print (process.list()? |> any .pid == pid)
  print (process.kill(pid, signal: "0") is Err(_))
}
