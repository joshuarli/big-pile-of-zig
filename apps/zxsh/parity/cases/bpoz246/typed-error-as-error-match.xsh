error Mine = Dns | Status

pure make(kind: Str) -> Error {
  match kind {
    "dns" => Mine.Dns("m")
    else => Mine.Status("bad")
  }
}

pure cause(failure: Error) -> Str {
  match failure {
    Mine.Status => "status"
    Mine.Dns => "dns"
    else => "else"
  }
}

for kind in ["dns", "status"] {
  let failure = make(kind)
  print f"{cause(failure)} {failure.message}"
}
