let root = fs.tempdir()?
defer root.close()?
root.write_atomic(p"kept", "one", replace: "regular_or_absent")?
root.write_atomic(p"kept", "two", mode: 0o640, replace: "regular_or_absent")?
root.symlink(target: p"kept", path: p"link")?
root.mkdir(p"dir")?
if let Err(failure) = root.write_atomic(p"link", "blocked", replace: "regular_or_absent") {
  print $failure.message
}
if let Err(failure) = root.write_atomic(p"dir", "blocked", replace: "regular_or_absent") {
  print $failure.message
}
print (root.read_text(p"kept")?)
root.write_atomic(p"link", "own", replace: "any")?
print (root.read_text(p"link")?)
if let Err(failure) = root.write_atomic(p"missing", "bad", replace: "always") {
  print $failure.message
}
print (root.exists(p"missing")?)
