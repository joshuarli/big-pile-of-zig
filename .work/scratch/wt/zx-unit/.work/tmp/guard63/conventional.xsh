proc sign(n: Int) -> Int {
  return -1 if n < 0
  return if n > 10 { 2 } else { 1 } if n > 0
  0
}
print ${sign(-4)} ${sign(3)} ${sign(30)} ${sign(0)}
for i in [1, 2, 3, 4, 5] {
  continue if i == 2
  break when i == 4
  print $i
}
let found = loop {
  break if true { "value" } else { "other" }
}
print $found
proc half(n: Int) -> Result[Int] {
  fail "odd" if n % 2 == 1
  Ok(n / 2)
}
print ${half(8)?} ${half(3) ?? -1}
exit 3 if sign(5) == 1
print unreachable
