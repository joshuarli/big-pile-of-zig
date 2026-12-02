pure negate(value) { -value }
pure forwarded(value) { negate(value) }
print forwarded(3s)
