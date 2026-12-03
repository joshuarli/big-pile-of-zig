proc divide(value, divisor: Int) [io, error] -> UInt {
  defer { print "clean" }
  value / divisor
}
divide(-9223372036854775807 - 1, -1)
