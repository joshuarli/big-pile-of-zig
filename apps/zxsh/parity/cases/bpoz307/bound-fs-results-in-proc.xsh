proc mk(dir: Path) [fs] -> Bool {
  var result = dir.mkdir(parents: false)
  if result is Err(_) {
    result = dir.mkdir(parents: true)
  }
  match result {
    Ok(_) => { return true }
    Err(failure) => { print $failure.message; return false }
  }
}
print $mk(p"x/y")
let w = p"f".write(b"", 0o644)
if w is Ok(_) { print "ok" }
