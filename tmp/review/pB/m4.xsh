let code = 3
proc f() [io] {
  defer { print "d1" }
  if true {
    defer { print "d2" }
    match code {
      1 => print "one"
      2 if false => print "two"
    }
  }
}
f()
