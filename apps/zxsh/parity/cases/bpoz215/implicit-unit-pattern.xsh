proc write(fails: Bool) [io, error] {
  if fails { error.fail("write failed") }
  io.flush_stdout()
}
if let Err(failure) = write(true) {
  assert failure.message == "write failed"
} else {
  assert false
}
if let Ok(_) = write(false) { print "flushed" } else { assert false }
