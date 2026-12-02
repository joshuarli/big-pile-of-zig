proc divide(value, divisor: Int) [io, error] -> UInt {
  defer { print "clean" }
  let raw = value / divisor
  print (raw)
  let whole: UInt = raw
  whole
}
divide(-9, 2)
