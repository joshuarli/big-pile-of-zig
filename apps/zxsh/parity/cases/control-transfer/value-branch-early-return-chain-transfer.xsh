pure pick(n: Int) -> Int {
  if n == 1 { 8 } else if n == 2 { return 7 } else { return 9 }
}
print ${pick(1)} ${pick(2)} ${pick(3)}
