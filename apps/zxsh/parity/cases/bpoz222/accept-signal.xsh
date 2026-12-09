let h = spawn run --accept=[0,143] /bin/sh -c "kill -TERM \$\$" ?
let result = wait h
test.error_kind(result, "signal")
if let Err(error) = result {
  print $error.message
}
