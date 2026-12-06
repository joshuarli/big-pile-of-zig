proc report(label: Str, result: Result[NetResponse, Error]) [io] {
  match result {
    Ok(response) => print f"{label}: {response.status}"
    Err(failure) => print f"{label}: {failure.message}"
  }
}

report("scheme", net.request({method: "GET", url: "ftp://127.0.0.1/"}))
report("no-scheme", net.request({method: "GET", url: "127.0.0.1/"}))
report("no-host", net.request({method: "GET", url: "http:///path"}))
report("port-range", net.request({method: "GET", url: "http://127.0.0.1:99999/"}))
report("port-digit", net.request({method: "GET", url: "http://127.0.0.1:x/"}))
report("port-empty", net.request({method: "GET", url: "http://127.0.0.1:/"}))
report("ipv6-open", net.request({method: "GET", url: "http://[::1/"}))
report("method", net.request({method: "TRACE", url: "http://127.0.0.1:1/"}))
report("method-case", net.request({method: "get", url: "http://127.0.0.1:1/"}))
report("header-empty", net.request({method: "GET", url: "http://127.0.0.1:1/", headers: [{name: "", value: "x"}]}))
report("header-name", net.request({method: "GET", url: "http://127.0.0.1:1/", headers: [{name: "a b", value: "x"}]}))
report("header-value", net.request({method: "GET", url: "http://127.0.0.1:1/", headers: [{name: "a", value: "x\ny"}]}))
report("refused", net.request({method: "GET", url: "http://127.0.0.1:1/"}))
report("refused-ipv6", net.request({method: "GET", url: "http://[::1]:1/"}))
report("body-file", net.request({method: "POST", url: "http://127.0.0.1:1/", body_file: p"missing-body"}))
report("ca-file", net.request({method: "GET", url: "http://127.0.0.1:1/", ca_certificate: p"missing.pem"}))
report("ca-unverified", net.request({method: "GET", url: "http://127.0.0.1:1/", ca_certificate: "missing.pem", tls_verify: false}))

match net.request({method: "GET", url: "http://127.0.0.1:1/"}) {
  Err(NetError.Connect {message, status}) => print f"typed connect: {message} {status ?? -1}"
  else => print "typed connect: other"
}
match net.request({method: "GET", url: "gopher://127.0.0.1/"}) {
  Err(NetError.Unsupported {message}) => print f"typed unsupported: {message}"
  else => print "typed unsupported: other"
}
match net.request({method: "GET", url: "http://127.0.0.1:1/", ca_certificate: p"missing.pem"}) {
  Err(NetError.TrustStore {message}) => print "typed trust store"
  else => print "typed trust store: other"
}
match net.request({method: "GET", url: "http://127.0.0.1:1/", headers: [{name: "a", value: "x\ny"}]}) {
  Err(NetError.Other {message}) => print f"typed other: {message}"
  else => print "typed other: other"
}

proc fetch(url: Str) [net] -> Result[Record, Error] {
  net.request({method: "GET", url: url})
}
match fetch("http://127.0.0.1:1/") {
  Ok(_) => print "record: ok"
  Err(failure) => print f"record: {failure.message}"
}
