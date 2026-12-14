# Origin: BPOZ-248, XSH 2c92eebef net_job.rs and lowered_run/module_net.rs: a mocked net.start admits a completed NetJob that wait or cancel consumes once.
let ctx = {name: "case", file: p"case.xsh", temp_root: p".", core_dir: p".", xsh_bin: p"."}
let url = "https://example.test/job"
let response: NetResponse = {status: 200, reason: "OK", bytes: 2, headers: [], url: url, effective_url: url, redirect_count: 0, body: b"ok", truncated: false}
test.mock(ctx, "net.start", {url: url}, Ok(response), times: 300)

proc show_wait(label: Str, job: NetJob) [net, io] {
  match job.wait() {
    Ok(answer) => print f"{label}: {answer.status} {answer.reason} {answer.body.utf8() ?? "?"}"
    Err(failure) => print f"{label}: {failure.message}"
  }
}

proc show_cancel(label: Str, job: NetJob) [net, io] {
  match job.cancel() {
    Ok(_) => print f"{label}: canceled"
    Err(failure) => print f"{label}: {failure.message}"
  }
}

let job = net.start({method: "GET", url: url})?
let alias = job
print f"alias equal {alias == job}"
show_wait("first wait", job)
show_wait("alias wait", alias)
show_cancel("alias cancel", alias)
test.error_kind(alias.wait(), "net-job-not-live")?

let other = net.start({method: "POST", url: url, body_text: "x"})?
print f"distinct {other == job}"
show_cancel("cancel", other)
show_wait("wait after cancel", other)

proc started(url: Str) [net, error] -> Result[NetJob] {
  net.start({method: "GET", url: url, max_body_bytes: 1})
}
let returned = started(url)?
show_wait("returned", returned)

match net.start({method: "GET", url: url, max_body_bytes: 67108865}) {
  Ok(_) => print "oversized admitted"
  Err(failure) => print f"oversized: {failure.message}"
}
var jobs = [net.start({method: "GET", url: url, max_body_bytes: 1})? for _ in range(64)]
match net.start({method: "GET", url: url, max_body_bytes: 1}) {
  Ok(_) => print "65th admitted"
  Err(failure) => print f"65th: {failure.message}"
}
test.error_kind(net.start({method: "GET", url: url, max_body_bytes: 1}), "net-overload")?
show_cancel("one", jobs[0])
let replacement = net.start({method: "GET", url: url, max_body_bytes: 1})?
show_wait("replacement", replacement)
for item in jobs { let _ = item.cancel() }

{
  let scoped = [net.start({method: "GET", url: url, max_body_bytes: 1})? for _ in range(64)]
  print f"scoped {scoped.len()}"
}
let after_scope = net.start({method: "GET", url: url, max_body_bytes: 1})?
show_wait("after scope", after_scope)

for _ in range(70) {
  let _ = net.start({method: "GET", url: url, max_body_bytes: 1})?
  continue
}
print "loop released"

let calls = test.calls(ctx, "net.start")
print f"calls {calls.len()}"
assert calls[1].args.method == "POST"
assert calls[1].args.body_text == "x"
