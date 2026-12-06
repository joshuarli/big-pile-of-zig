pure label(result: Result[NetResponse, Error]) -> Str {
  match result {
    Ok(response) => f"ok-{response.status}"
    Err(NetError.Connect {message}) => f"connect {message.byte_len() > 0}"
    Err(NetError.Unsupported {..}) => "unsupported"
    Err(e) => f"other {e.message}"
  }
}

print label(net.request({method: "GET", url: "http://127.0.0.1:1/"}))
print label(net.request({method: "GET", url: "ftp://127.0.0.1/"}))
print label(Err(error.failure("plain")))
