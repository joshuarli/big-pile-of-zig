# An invalid declaration after a print and a file write rejects the whole
# program: neither effect may happen.
print "before"
run touch marker
pure later() -> Int {
  return "not an Int"
}
