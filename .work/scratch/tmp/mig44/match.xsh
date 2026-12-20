use choice as c
let x: c.Choice = c.Selected(7)
match x { c.Selected(number) => print $number, c.Empty => print "empty" }
