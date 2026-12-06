fp"dir".mkdir()?
fp"dir/file".write("seed")?
if let Err(_) = fp"dir/file/sub".mkdir() { print "mkdir failed" }
if let Err(_) = fp"dir/made".mkdir() { print "unexpected" } else { print "made" }
if let Err(failure) = fp"dir/file/file".write("x") { print f"write failed: {failure.message}" }
if let Ok(_) = fp"dir/file".write("x") { print "wrote" }
if let Err(_) = fp"dir/file2".write(b"y") { print "no" } else { print "wrote bytes" }
var written = Ok(0)
written = match fp"dir/file/f".write("z") {
  Ok(_) => Ok(0)
  Err(failure) => Err(failure)
}
if let Err(failure) = written { print f"match failed: {failure.message}" }
written = match fp"dir/g".write("z") {
  Ok(_) => Ok(1)
  Err(failure) => Err(failure)
}
print ${written ?? -1}
match fp"dir/file/h".write(b"") {
  Ok(_) => {}
  Err(failure) => {
    print f"statement match: {failure.message}"
  }
}
match fp"dir/h".write(b"") {
  Ok(_) => print "statement ok"
  Err(_) => {}
}
proc save(target: Path, text: Str) [fs, io] -> Int {
  if let Err(_) = target.write(text) { return 1 }
  0
}
print ${save(fp"dir/file/p", "t")} ${save(fp"dir/p", "t")}
proc ensure(target: Path) [fs] -> Bool {
  if let Err(_) = target.mkdir() { return false }
  true
}
print ${ensure(fp"dir/e")} ${ensure(fp"dir/e")}
print ${fp"dir/g".read_text()?}
