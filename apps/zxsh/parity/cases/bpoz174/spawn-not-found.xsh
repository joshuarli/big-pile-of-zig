let missing = spawn run /nonexistent/zxsh-command
match missing {
  Ok(_) => print "unexpected"
  Err(e) => print $e.message
}
test.error_kind(missing, "not-found")
let h = spawn run /nonexistent/zxsh-command ?
print "unreachable"
