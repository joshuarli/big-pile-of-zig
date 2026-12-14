# Origin: BPOZ-249, XSH 2c92eebef src/runtime/eval/lowered_run/module_net.rs eval_lowered_net_request_many_values and eval_lowered_net_download_many_values: a batch consults its test mock first, then reads its items and `concurrency` and refuses a bad batch before any transfer.
let ctx = {name: "case", file: p"case.xsh", temp_root: p".", core_dir: p".", xsh_bin: p"."}

proc report(label: Str, result: Result[List[Result[NetResponse, Error]], Error]) [io] {
  match result {
    Ok(items) => print f"{label}: {items.len()} items"
    Err(failure) => print f"{label}: {failure.message}"
  }
}


test.error_kind(net.request_many({requests: [], concurrency: 0}), "net-concurrency")?
test.error_kind(net.download_many({downloads: [], concurrency: -1}), "net-concurrency")?
test.error_kind(net.request_many({requests: [], concurrency: "2"}), "type-error")?
test.error_kind(net.request_many({pool: "x"}), "net-request-many")?
test.error_kind(net.download_many({pool: "x"}), "net-download-many")?
test.error_kind(net.download_many({downloads: 1}), "type-error")?
report("zero", net.request_many({requests: [], concurrency: 0}))
report("negative", net.request_many({requests: [], concurrency: -1}))
report("text", net.request_many({requests: [], concurrency: "2"}))
report("missing", net.request_many({pool: "x"}))
report("not-list", net.request_many({requests: "x"}))
report("empty", net.request_many({requests: []}))
report("scheme-only", net.request_many({requests: [{method: "GET", url: "ftp://example.test/"}], concurrency: 1}))
match net.download_many({downloads: [], concurrency: 0}) {
  Ok(items) => print f"download-zero: {items.len()} items"
  Err(failure) => print f"download-zero: {failure.message}"
}
match net.download_many({concurrency: 1}) {
  Ok(items) => print f"download-missing: {items.len()} items"
  Err(failure) => print f"download-missing: {failure.message}"
}
match net.download_many({downloads: 1}) {
  Ok(items) => print f"download-not-list: {items.len()} items"
  Err(failure) => print f"download-not-list: {failure.message}"
}
match net.download_many({downloads: []}) {
  Ok(items) => print f"download-empty: {items.len()} items"
  Err(failure) => print f"download-empty: {failure.message}"
}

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
let refused = net.request({method: "GET", url: "ftp://example.test/refused"})
test.mock(ctx, "net.request_many", {pool: "mocked"}, Ok([Ok(response), refused]))
let mocked = net.request_many({requests: [{method: "GET", url: url}, {url: "not even checked"}], pool: "mocked", concurrency: 0})?
print f"mocked {mocked.len()} {mocked[0]?.status} {mocked[0]?.body.utf8()?}"
match mocked[1] {
  Ok(_) => print "mocked item succeeded"
  Err(failure) => print f"mocked item: {failure.message}"
}
report("unmatched", net.request_many({requests: [], pool: "other"}))
print f"request calls {test.calls(ctx, "net.request_many").len()}"
assert json.get(test.calls(ctx, "net.request_many")[0].args, ["requests", 1, "url"])? == "not even checked"

let saved: NetResponse = {status: 200, reason: "OK", bytes: 4, headers: [], url: url, effective_url: url, redirect_count: 1, body: b"", truncated: false}
test.mock(ctx, "net.download_many", {}, Ok([Ok(saved)]), times: 2)
let fetched = net.download_many({downloads: [{url: url, dest: p"out.bin"}]})?
print f"download {fetched.len()} {fetched[0]?.redirect_count}"
match net.download_many({downloads: 5}) {
  Ok(items) => print f"download-again: {items.len()} items"
  Err(failure) => print f"download-again: {failure.message}"
}
match net.download_many({downloads: []}) {
  Ok(items) => print f"download-spent: {items.len()} items"
  Err(failure) => print f"download-spent: {failure.message}"
}
print f"download calls {test.calls(ctx, "net.download_many").len()} total {test.calls(ctx).len()}"
