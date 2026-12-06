tempdir d {
  let f = fp"{d}/x"
  if f.write("k") is Err(_) or fp"{d}/y".mkdir() is Err(_) {
    print "first failed"
  }
  if fp"{d}/missing/z".write("k") is Err(_) {
    print "write failed"
  }
  if fp"{d}/y".mkdir() is Err(_) {
    print "mkdir failed"
  }
  if f.write("again") is Ok(_) {
    print "rewrote"
  }
  match fp"{d}/missing/w".write("k") {
    Ok(_) => print "wrote"
    Err(_) => print "match failed"
  }
}
proc noted(dir: Path) [fs] {
  if fp"{dir}/missing/q".write("k") is Err(_) {
    print "in proc failed"
  }
}
tempdir e {
  noted(e)
}
