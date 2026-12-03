defer { print "last" }
defer { error.fail("cleanup") }
print "body"
