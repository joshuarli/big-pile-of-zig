let bad = process.set_group_id(pid: 0, pgid: -1)
test.error_kind(bad, "pid-range")
test.error_kind(process.set_group_id(2147483648, 0), "pid-range")
let missing = process.set_group_id(2000000000, 0)
test.error_kind(missing, "process-set-group-id")
if let Err(e) = missing {
  assert e.errno == 3
}
