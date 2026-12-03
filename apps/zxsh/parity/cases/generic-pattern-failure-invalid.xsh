pure failure(result) {
  if let Err(value) = result { value } else { "ok" }
}
print "must not run"
print failure(7)
