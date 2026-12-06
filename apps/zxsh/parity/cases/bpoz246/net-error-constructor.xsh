pure make(kind: Str, status: Int? = null) -> Error {
  match kind {
    "dns" => NetError.Dns(message: "m", status: null)
    "status" => NetError.Status(message: "bad", status:)
    else => NetError.Other(message: "o", status: null)
  }
}

pure cause(failure: Error) -> Str {
  match failure {
    NetError.Status {status} => f"status-{status ?? 0}"
    NetError.Dns => "dns"
    else => "else"
  }
}

for kind in ["dns", "status", "x"] {
  let failure = make(kind, status: 404)
  print f"{cause(failure)} {failure.message}"
}
proc boom() [error] -> Result[Int] { Err(NetError.Connect(message: "refused", status: null)) }
match boom() {
  Ok(_) => print "ok"
  Err(NetError.Connect {message}) => print f"connect {message}"
  Err(e) => print f"other {e.message}"
}
