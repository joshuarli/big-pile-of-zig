pure f(n: Int) -> UInt {
  let c: UInt? = n
  c ?? 0
}
print (f(-1))
