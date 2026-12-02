proc pair(right: Int, left: Int) [io, error] -> Result[Int] {
  defer { print "cleanup" }
  fail "bad input" unless left > 0
  fail "over limit" when right > 8
  print "body"
  left * 10 + right
}
print ${pair(right: 2, left: 1)?}
print ${pair(right: 2, left: 0)?}
