proc divide(value, divisor: Int) [io, error] -> UInt {
  defer { print "clean" }
  value / divisor
}
divide(-9, 2)
