pure success(result) {
  if let Ok(value) = result { value + 1 } else { 0 }
}
print "must not run"
print success(7)
