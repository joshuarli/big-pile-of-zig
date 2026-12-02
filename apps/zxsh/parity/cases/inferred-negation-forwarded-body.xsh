pure negate(value) { -value }
pure bad(value) { let negated = negate(value); if value { negated } else { negated } }
print "unreachable"
