error Left = Oops
pure wrong(b: Bool) -> Result[Int] {
  Err(if b { Left.Oops("a") } else { 2 })
}
print "must not run"
