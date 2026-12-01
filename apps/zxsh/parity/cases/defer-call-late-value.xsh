proc log(value: Int) [io] { print $value }
proc sample() [io, error] {
  var n = 1
  defer log(n)
  n = 2
}
sample()
