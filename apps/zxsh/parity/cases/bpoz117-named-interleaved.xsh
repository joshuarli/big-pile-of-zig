proc value(n: Int) -> Int {
  print $n
  n
}
pure sum(left: Int, right: Int) -> Int { left + right }
print sum(right: value(2), value(3))
