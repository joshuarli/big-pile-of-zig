pure cause(failure: Error) -> Str {
  match failure {
    NetError.Status {status} => f"status-{status ?? 0}"
    NetError.Connect => "connect"
    NetError.Unsupported {message: m} => f"unsupported {m}"
    NetError.Other => "other"
    else => "not-a-net-error"
  }
}

proc outcome(result: Result[NetResponse, Error]) -> Str {
  match result {
    Ok(response) => f"ok-{response.status}"
    Err(failure) => {
      if let NetError.Connect {status} = failure { print f"connect status {status ?? -1}" }
      cause(failure)
    }
  }
}

print outcome(net.request({method: "GET", url: "http://127.0.0.1:1/"}))
print outcome(net.request({method: "GET", url: "ftp://127.0.0.1/"}))
print cause(error.failure("plain"))
