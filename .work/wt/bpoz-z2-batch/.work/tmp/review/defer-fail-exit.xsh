proc work() -> Result[Int] {
  defer { print "first"; exit 4 }
  defer { print "second"; exit 5 }
  fail "original"
}
let _ = work()?
