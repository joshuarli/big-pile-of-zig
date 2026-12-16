##! Single-use deferred cleanup helper fixture.
proc cleanup() [] -> Unit {
  print "café"
}
defer cleanup()
print "body"
