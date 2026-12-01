proc divide(value: Int, divisor: Int) [io, error] -> UInt {
  let raw = value / divisor
  print (raw)
  let whole: UInt = raw
  whole
}
divide(-9, 2)
