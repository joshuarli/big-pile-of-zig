let h = spawn run --accept=[7] /bin/sh -c "exit 0" ?
let result = process.wait_timeout([h], 10s)
test.error_kind(result, "unexpected-exit")
