pure kind(failure: Error) -> Str {
  match failure {
    is PermissionDenied => "permission_denied"
    is NotFound => "not_found"
    else => "read_failure"
  }
}
proc probe(path: Path) [fs] -> Str {
  match path.read_text() {
    Ok(_) => "ok"
    Err(failure) => kind(failure)
  }
}
print (probe(p"/nonexistent/zz"))
print (kind(error.failure("x")))
