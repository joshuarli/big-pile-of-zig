pure branch(n: Int) -> Int {
  if n == 0 { 1 } else { branch(n - 1) + branch(n - 1) }
}
print branch(15)
