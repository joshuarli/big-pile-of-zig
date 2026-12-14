# Origin: BPOZ-248, XSH 2c92eebef lowered_run/module_net.rs and net_job.rs: net.start validates its request before a mock answers, passes a mocked failure through, and reserves the default body limit.
let ctx = {name: "case", file: p"case.xsh", temp_root: p".", core_dir: p".", xsh_bin: p"."}
let url = "https://example.test/start"
let response: NetResponse = {status: 204, reason: "No Content", bytes: 0, headers: [], url: url, effective_url: url, redirect_count: 0, body: b"", truncated: false}

proc show(label: Str, started: Result[NetJob]) [net, io] {
  match started {
    Ok(job) => {
      match job.wait() {
        Ok(answer) => print f"{label}: job {answer.status}"
        Err(failure) => print f"{label}: wait {failure.message}"
      }
    }
    Err(failure) => print f"{label}: {failure.message}"
  }
}

show("unmocked bad url", net.start({method: "GET", url: "ftp://example.test/"}))
test.mock(ctx, "net.start", {url: url}, Ok(response), times: 20)
show("bad method", net.start({method: "TRACE", url: url}))
show("bad scheme", net.start({method: "GET", url: "ftp://example.test/"}))
show("bad header", net.start({method: "GET", url: url, headers: [{name: "a b", value: "x"}]}))
show("unmatched", net.start({method: "GET", url: "https://example.test/other"}))
print f"calls {test.calls(ctx, "net.start").len()}"
proc failing() [error] -> Result[NetResponse] { fail "mocked failure" }
test.mock(ctx, "net.start", {url: "https://example.test/fail"}, failing())
show("mocked failure", net.start({method: "GET", url: "https://example.test/fail"}))
show("matched", net.start({method: "GET", url: url}))
let held = [net.start({method: "GET", url: url})? for _ in range(6)]
show("seventh default", net.start({method: "GET", url: url}))
show("small", net.start({method: "GET", url: url, max_body_bytes: 4194304}))
show("over", net.start({method: "GET", url: url, max_body_bytes: 1}))
for job in held { let _ = job.cancel() }
show("released", net.start({method: "GET", url: url}))
print f"calls {test.calls(ctx, "net.start").len()}"
match test.mock(ctx, "net.start", {url: url}, Ok(1)) {
  Ok(_) => print "int mock accepted"
  Err(failure) => print f"int mock: {failure.message}"
}
