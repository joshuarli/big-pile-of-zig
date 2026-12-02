pure negate(value) { -value }
pure forwarded(value) { negate(value) }
assert forwarded(4) == -4
assert forwarded(2.5) == -2.5
assert negate(-3) == 3
print "negated"
