proc divide(value: Int, divisor: Int) [io, error] -> UInt {
  defer { print "clean" }
  value / divisor
}
divide(-9, 2)
