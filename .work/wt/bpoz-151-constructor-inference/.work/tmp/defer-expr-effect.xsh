proc log(value: Int) [io] { print $value }
proc sample() [io] {
  defer log(1)
}
sample()
