let xs = [1, 2]
match xs {
  [] => print "empty"
  [x] => print "one"
  [x, y, ..] => print "many $x $y"
}
