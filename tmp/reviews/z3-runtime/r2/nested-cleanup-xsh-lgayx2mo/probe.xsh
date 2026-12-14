proc fail_both() [io, fs, env, error] -> Result[Unit] {
  defer { print "outer regular" }
  errdefer { print "outer error" }
  tempdir root at p"sealed" {
    defer { print "inner regular" }
    errdefer { print "inner error" }
    fp"{root}/item".write("file")?
    root.chmod(0o500)?
    fail "body failed"
  }
}
let result = fail_both()
match result {
  Ok(_) => print "ok"
  Err(e) => print $e.message
}
p"sealed".chmod(0o700)?
