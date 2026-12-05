proc payload() [] -> Int {
  print "payload"
  1
}
for item in [1, 2] {
  print $item
  break payload()
}
print "done"
