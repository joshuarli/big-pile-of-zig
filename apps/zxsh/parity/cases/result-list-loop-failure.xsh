proc bad() [error] -> Result[List[Int]] { fail "boom" }
proc good() -> Result[List[Int]] { Ok([1, 2]) }
proc direct() [error, io] -> Result[Int] {
  var total = 0
  for x in good() { total += x; print $x }
  for x in bad() { total += x; print "never" }
  Ok(total)
}
print ${direct()?}
print "unreached"
