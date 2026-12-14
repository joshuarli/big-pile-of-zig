# Origin: BPOZ-258, XSH 2c92eebef tests/xsh/resource-ownership.xsh:423-435: a NetJob that crosses into a multi-worker par-map stage is not live there; each worker mocks and starts its own job.
let ctx = {name: "case", file: p"case.xsh", temp_root: p".", core_dir: p".", xsh_bin: p"."}
let url = "https://example.test/resource"
let response: NetResponse = {status: 200, reason: "OK", bytes: 2, headers: [], url: url, effective_url: url, redirect_count: 0, body: b"ok", truncated: false}
test.mock(ctx, "net.start", {url: url}, Ok(response))
let parent = net.start({method: "GET", url: url})?
let results = [1, 2] |> par-map(jobs: 2) { |_|
  test.mock(ctx, "net.start", {url: url}, Ok(response))
  let local = net.start({method: "GET", url: url})?
  let a = match parent.wait() { Ok(_) => "ok", Err(e) => e.message }
  let b = match parent.cancel() { Ok(_) => "ok", Err(e) => e.message }
  let body = local.wait()?.body
  [a, b, f"{body == b"ok"}"]
}
print results[0].join("|")
print results[1].join("|")
print (parent.wait()?.body == b"ok")
