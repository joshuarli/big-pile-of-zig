proc choose(found: Bool) {
  if found {
    7
  } else {
    fail "missing"
  }
}
print choose(true)?
match choose(false) {
  Ok(_) => assert false
  Err(failure) => assert failure.message == "missing"
}

proc choose_reversed(found: Bool) {
  if ! found {
    fail "missing"
  } else {
    11
  }
}

assert choose_reversed(true)? == 11
match choose_reversed(false) {
  Ok(_) => assert false
  Err(failure) => assert failure.message == "missing"
}
