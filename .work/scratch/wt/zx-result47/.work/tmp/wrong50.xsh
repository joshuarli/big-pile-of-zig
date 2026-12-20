error Left = Oops
error Right = Oops
pure wrong(b: Bool) -> Result[Int] {
  Err(if b { Left.Oops("a") } else { Right.Oops("b") })
}
print "must not run"
