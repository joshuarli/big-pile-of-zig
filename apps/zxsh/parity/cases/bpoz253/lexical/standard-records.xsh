proc main() [error] {
  let url = "https://example.test/x"
  let response: NetResponse = {
    status: 200,
    reason: "OK",
    bytes: 0,
    headers: [],
    url: url,
    effective_url: url,
    redirect_count: 0,
    body: b"",
    truncated: false,
  }
  print ${response.status}
  print ${response.headers.len()}
  let h: NetHeader = {name: "a", value: "b"}
  let r2: NetResponse = {...response, headers: [h], status: 404}
  print f"{r2.status} {r2.headers.len()} {r2.headers[0].name}"
}
main()
proc measured() [process, time, error] {
  let m: MeasuredCommand = time.measure(process.command_argv("true", ["true"]))?
  print ${m.status.exited_with(0)}
}
measured()
