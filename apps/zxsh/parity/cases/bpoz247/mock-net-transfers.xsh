# Origin: BPOZ-247, XSH 2c92eebef module_net.rs: net.request, net.download and net.upload consult test mocks before reading the request.
let ctx = {name: "case", file: p"case.xsh", temp_root: p".", core_dir: p".", xsh_bin: p"."}

let url = "https://example.test/mocked"
let response: NetResponse = {
  status: 201,
  reason: "Created",
  bytes: 2,
  headers: [{name: "x-mock", value: "yes"}],
  url: url,
  effective_url: url,
  redirect_count: 0,
  body: b"hi",
  truncated: false,
}
test.mock(ctx, "net.request", {url: url, method: "POST"}, Ok(response))
let answer = net.request({url: url, method: "POST", body_text: "payload"})?
print f"{answer.status} {answer.reason} {answer.headers[0].value}"
let call = test.calls(ctx, "net.request")[0]
assert call.args.url == url
assert call.args.method == "POST"
assert call.args.body_text == "payload"

let unmatched = net.request({url: "not a url"})
if let Err(e) = unmatched {
  print $e.message
} else {
  print "an unmatched request succeeded"
}
test.error_kind(net.request({url: "not a url"}), "test-unmatched-mock")?
print f"requests {test.calls(ctx, "net.request").len()}"

let saved: NetResponse = {status: 200, reason: "OK", bytes: 4, headers: [], url: url, effective_url: url, redirect_count: 1, body: b"", truncated: false}
test.mock(ctx, "net.download", {dest: p"out.bin"}, Ok(saved))
let download = net.download({url: url, dest: p"out.bin"})?
print f"download {download.status} {download.redirect_count}"
assert test.calls(ctx, "net.download")[0].args.dest == p"out.bin"

let live = net.upload({url: "ftp://example.test/x", source: p"missing.bin"})
if let Err(e) = live {
  print f"live upload {e.message}"
}
assert test.calls(ctx, "net.upload").is_empty(), "an unmocked upload was recorded"
test.mock(ctx, "net.upload", {source: p"missing.bin"}, Ok(saved))
print f"upload {net.upload({url: "ftp://example.test/x", source: p"missing.bin"})?.bytes}"
assert test.calls(ctx, "net.upload").len() == 1
print f"total {test.calls(ctx).len()}"
