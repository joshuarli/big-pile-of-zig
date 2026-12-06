# Origin: BPOZ-258, XSH 2c92eebef tests/xsh/resource-ownership.xsh:402-421: a process handle and a temporary root that cross a multi-worker par-map stage are not live on the other side.
let parent = spawn run sleep 30 ?
defer parent.cancel(kill_after: 0ms)
let results = [1, 2] |> par-map(jobs: 2) { |_|
  let local = spawn run true ?
  defer local.cancel(kill_after: 0ms)
  let a = match parent.cancel(kill_after: 0ms) { Ok(_) => "ok", Err(e) => e.message }
  let b = match wait parent { Ok(_) => "ok", Err(e) => e.message }
  let c = match process.wait_any([parent]) { Ok(_) => "ok", Err(e) => e.message }
  let d = match process.wait_ready([parent]) { Ok(_) => "ok", Err(e) => e.message }
  let f = match process.wait_timeout([parent], 0ms) { Ok(_) => "ok", Err(e) => e.message }
  let g = match wait [parent] { Ok(_) => "ok", Err(e) => e.message }
  let status = wait local?
  [a, b, c, d, f, g, f"{status.ok}", f"{parent.pid > 0}"]
}
print results[0].join("|")
print results[1].join("|")
print (process.list()? |> any .pid == parent.pid)
let proot = fs.tempdir()?
defer proot.close()
let closes = [1, 2] |> par-map(jobs: 2) { |_| match proot.close() { Ok(_) => "ok", Err(e) => e.message } }
print closes.join("|")
print proot.exists(p".")?
