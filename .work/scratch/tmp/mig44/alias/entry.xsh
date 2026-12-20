use choice as c
let value: c.Alias = .Selected(7)

match value {
  c.Selected(number) => print $number
  c.Empty => print "empty"
}
