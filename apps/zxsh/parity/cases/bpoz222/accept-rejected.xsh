let h = spawn run --accept=[7] /bin/sh -c "exit 0" ?
let result = wait h
test.error_kind(result, "unexpected-exit")
if let Err(error) = result {
  print $error.message
}
