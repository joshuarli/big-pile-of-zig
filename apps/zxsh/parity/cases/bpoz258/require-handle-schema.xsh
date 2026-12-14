# Origin: BPOZ-258, XSH 2c92eebef tests/xsh/resource-ownership.xsh:142-172: require() narrows to ProcessHandle and NetJob, and an outward assignment keeps the handle live.
let ctx = {name: "case", file: p"case.xsh", temp_root: p".", core_dir: p".", xsh_bin: p"."}
let url = "https://example.test/resource"
let response: NetResponse = {status: 200, reason: "OK", bytes: 2, headers: [], url: url, effective_url: url, redirect_count: 0, body: b"ok", truncated: false}
test.mock(ctx, "net.start", {url: url}, Ok(response), times: 2)
proc children() [process, error] {
  var kept = null
  {
    let child = spawn run sleep 30 ?
    { kept = child }
  }
  let child = kept.require(ProcessHandle)?
  defer child.cancel(kill_after: 0ms)
  print (process.list()? |> any .pid == child.pid)
  print (kept.require(NetJob) is Err(_))
}
proc jobs(url: Str) [net, error] {
  var kept = null
  {
    let job = net.start({method: "GET", url: url})?
    { kept = job }
  }
  let job = kept.require(NetJob)?
  print (job.wait()?.body == b"ok")
  print (kept.require(ProcessHandle) is Err(_))
}
children()?
jobs(url)?
let erased: Any = 1
print (erased.require(FsRoot) is Err(_))
