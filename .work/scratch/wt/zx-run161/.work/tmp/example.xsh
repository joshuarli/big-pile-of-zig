let timed = try run.text --timeout=50ms /bin/sleep 5
if let Err(error) = timed {
  assert error is ProcessError.Timeout
  assert !(error is ProcessError.NotFound)
} else { assert false, "expected timeout" }
let blocked = p"/dev/null/dir"
var count = 0
for failure in [blocked.mkdir(), blocked.write("x"), blocked.copy(to: blocked)] {
  if let Err(error) = failure {
    assert blocked.display() in error.message
    count += 1
  }
}
assert count == 3
