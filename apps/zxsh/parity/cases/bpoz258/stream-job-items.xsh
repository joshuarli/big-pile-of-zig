# Origin: BPOZ-258, XSH 2c92eebef tests/fixtures/runtime/resource_producers.xsh:41: a producer yields mocked net jobs that the consumer waits on after the producer ends.
let ctx = {name: "case", file: p"case.xsh", temp_root: p".", core_dir: p".", xsh_bin: p"."}
let url = "https://example.test/resource"
let response: NetResponse = {status: 200, reason: "OK", bytes: 2, headers: [], url: url, effective_url: url, redirect_count: 0, body: b"ok", truncated: false}
test.mock(ctx, "net.start", {url: url}, Ok(response), times: 2)
stream jobs(url: Str) [net, error] -> Stream[NetJob] {
  yield net.start({method: "GET", url: url})?
  yield net.start({method: "GET", url: url})?
}
let started = jobs(url) |> collect()
print started.len()
for job in started { print (job.wait()?.body == b"ok") }
