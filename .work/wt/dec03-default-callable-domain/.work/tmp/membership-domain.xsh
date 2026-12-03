pure absent(item) { item not in [] }
assert absent(1)
assert absent({label: "x"})
proc needle() [] -> Unit { print "needle" }
assert needle() not in []
