if let Err(failure) = p"limited-mode".write("content", mode: 0o600) {
  assert failure.errno == 27, failure.message
  assert failure.message.ends_with("File too large (os error 27)"), failure.message
} else { assert false }
if let Err(failure) = p"limited".write("content") {
  assert failure.errno == 27, failure.message
} else { assert false }
if let Err(failure) = p"limited-new".write_new("content") {
  assert failure.errno == 27, failure.message
} else { assert false }
if let Err(failure) = p"limited-new".write_new("content") {
  assert failure.errno == 17, failure.message
} else { assert false }
if let Err(failure) = p"/dev/full".write(b"x") {
  assert failure.errno == 28, failure.message
} else { assert false }
p"empty".write("", mode: 0o600)
print "EFBIG, EEXIST, ENOSPC and empty writes preserved"
