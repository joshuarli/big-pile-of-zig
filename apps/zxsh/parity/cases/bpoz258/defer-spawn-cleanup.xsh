# Origin: BPOZ-258, XSH 2c92eebef tests/xsh/resource-ownership.xsh:89-114: a defer sees its scope's activities stopped but its root usable, and a child or root it creates is released with that scope.
let ctx = {name: "case", file: p"case.xsh", temp_root: p".", core_dir: p".", xsh_bin: p"."}
let url = "https://example.test/resource"
let response: NetResponse = {status: 200, reason: "OK", bytes: 2, headers: [], url: url, effective_url: url, redirect_count: 0, body: b"ok", truncated: false}
test.mock(ctx, "net.start", {url: url}, Ok(response))
proc scenario(url: Str) [fs, process, net, error] {
  var usable_in_defer = false
  var quiet_in_defer = false
  var cleanup_root_path = null
  var cleanup_child_pid = null
  let root_path = {
    let root = fs.tempdir()?
    let child = spawn run sleep 30 ?
    let job = net.start({method: "GET", url: url})?
    defer {
      usable_in_defer = root.exists(p".") ?? false
      quiet_in_defer = ! (process.list()? |> any .pid == child.pid) and job.wait() is Err(_)
      let born_root = fs.tempdir()?
      cleanup_root_path = born_root.host_path()?
      let born_child = spawn run sleep 30 ?
      cleanup_child_pid = born_child.pid
    }
    root.host_path()?
  }
  print $usable_in_defer
  print $quiet_in_defer
  print root_path.exists()?
  print cleanup_root_path.require(Path)?.exists()?
  print (process.list()? |> any .pid == cleanup_child_pid.require(Int)?)
}
scenario(url)?
