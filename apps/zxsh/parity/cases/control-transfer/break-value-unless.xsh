proc condition(selected: Bool) [] -> Bool {
  print "condition"
  return selected
}
proc payload() [] -> Int {
  print "payload"
  return 7
}
let value = loop {
  break payload() unless condition(true)
  break payload() when condition(true)
}
print $value
let other = loop {
  break 1 unless false
}
print $other
