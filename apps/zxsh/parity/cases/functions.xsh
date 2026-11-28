let base = 10
pure square(x: Int) -> Int {
  return x * x
}
pure fact(n: Int) -> Int {
  if n <= 1 {
    return 1
  }
  return n * fact(n - 1)
}
pure pick(flag: Bool, yes: Str, no: Str) -> Str {
  if flag { yes } else { no }
}
var counter = 0
proc bump(by: Int) {
  counter = counter + by
  print "bumped to" $counter "from base" $base
}
bump(2)
bump(square(3))
print ${fact(20)} ${pick(true, "y", "n")} ${pick(false, "y", "n")}
print ${early(5)}
pure early(n: Int) -> Int {
  if n > 3 {
    return 100
  }
  n
}
