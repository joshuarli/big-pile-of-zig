proc divide(value, divisor: Int) [io, error] -> UInt {
  let raw = value / divisor
  print (raw)
  let whole: UInt = raw
  whole
}
divide(8s, 2)
